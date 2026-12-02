//
//  MockInsulinDeliveryPumpTests.swift
//  InsulinDeliveryServiceKit
//
//  Created by Nathaniel Hamming on 2026-11-05.
//  Copyright © 2026 Tidepool Project. All rights reserved.
//

import XCTest
import BluetoothCommonKit
@testable import InsulinDeliveryServiceKit

/// The simulated pump's delivery behaviour as a controller sees it: therapy stop, temp basal expiry and
/// reporting, basal profile writes and the reservoir estimate.
class MockInsulinDeliveryPumpTests: XCTestCase {
    private var server: MockGATTService!
    private var queue: MockMessageQueue!
    private var pump: MockInsulinDeliveryPump!

    /// A pump that is primed, running, with a complete activated profile, so commands are accepted.
    override func setUp() {
        server = MockGATTService()
        queue = MockMessageQueue(gattServer: server)
        var status = MockInsulinDeliveryPumpStatus.withBasalProfile
        status.pumpState.deviceInformation?.pumpOperationalState = .ready
        status.pumpState.deviceInformation?.therapyControlState = .run
        status.basalRateProfileActivated = true
        pump = MockInsulinDeliveryPump(gattServer: server, messageQueue: queue, status: status)
    }

    override func tearDown() {
        pump.deliveryTimer?.invalidate()
    }

    private var historyEventTypes: [IDHistoryEventType] {
        pump.recordAccessControlPoint.storedHistoryEvents.map(\.type)
    }

    // MARK: Stop and resume

    func testStopCancelsTheActiveBolusAndTempBasal() {
        let bolusID = pump.setBolus(2, activationType: .manualBolus)
        XCTAssertTrue(pump.setTempBasal(rate: 1.5, duration: .minutes(30), deliveryContext: .aidController, now: Date(), changeTempBasal: false))
        XCTAssertTrue(pump.isBolusActive)
        XCTAssertNotNil(pump.status.tempBasal)

        XCTAssertTrue(pump.setTherapyControlState(.stop))
        XCTAssertEqual(pump.therapyState, .stop)
        XCTAssertFalse(pump.isBolusActive)
        XCTAssertNil(pump.status.tempBasal)
        XCTAssertEqual(pump.status.activeBolusDeliveryStatus.progressState, .noActiveBolus)

        // The controller can reconstruct what happened from the history alone.
        let types = historyEventTypes
        XCTAssertTrue(types.contains(.bolusDeliveredPart1), "bolus \(bolusID) should have a delivered event")
        XCTAssertTrue(types.contains(.tempBasalRateAdjustmentEnded))
        XCTAssertEqual(types.last, .therapyControlStateChanged)
    }

    func testStoppedTherapyDeliversNoBasalAndResumeDoesNotChargeTheGap() {
        XCTAssertTrue(pump.setTherapyControlState(.stop))
        let now = Date()
        // Two hours stopped, with the accounting run as a Status Reader request would run it: nothing delivered.
        pump.status.updateDelivery(until: now.addingTimeInterval(.hours(2)))
        XCTAssertEqual(pump.status.basalDelivered, 0, accuracy: 0.001)   // microseconds ran before the stop

        // Resume, then an hour of delivery: one hour at the profile rate, not three.
        XCTAssertTrue(pump.setTherapyControlState(.run))
        pump.status.updateDelivery(until: Date().addingTimeInterval(.hours(1)))
        XCTAssertEqual(pump.status.basalDelivered, 1, accuracy: 0.001)
    }

    func testStopIsAcceptedWithoutAnActivatedProfileButRunIsNot() {
        pump.status.basalRateProfileActivated = false
        XCTAssertTrue(pump.setTherapyControlState(.stop))
        XCTAssertFalse(pump.setTherapyControlState(.run))
    }

    // MARK: Temp basal

    func testTempBasalRemainingDurationCountsDown() throws {
        XCTAssertTrue(pump.setTempBasal(rate: 2, duration: .minutes(30), deliveryContext: .aidController, now: Date(), changeTempBasal: false))
        let delivery = pump.getActiveBasalDelivery()
        XCTAssertEqual(delivery.tempBasalRate, 2)
        XCTAssertEqual(delivery.tempBasalDurationProgrammed, .minutes(30))
        let remaining = try XCTUnwrap(delivery.tempBasalDurationRemaining)
        XCTAssertTrue(remaining > .minutes(29) && remaining <= .minutes(30), "remaining \(remaining)")
    }

    func testExpiredTempBasalIsRecordedAndTheScheduleResumes() {
        // Start it an hour ago so the next delivery update finds it finished.
        pump.status.setTempBasal(unitsPerHour: 2, duration: .minutes(30), at: Date().addingTimeInterval(-.hours(1)))
        let eventsBefore = historyEventTypes.count

        let delivery = pump.getActiveBasalDelivery()
        XCTAssertNil(delivery.tempBasalRate)
        XCTAssertEqual(delivery.rate, 1)   // back on the profile
        XCTAssertNil(pump.status.tempBasal)
        let added = Array(historyEventTypes.dropFirst(eventsBefore))
        XCTAssertEqual(added, [.tempBasalRateAdjustmentEnded, .deliveredBasalRateChanged])

        // A second update must not record the expiry again.
        _ = pump.getActiveBasalDelivery()
        XCTAssertEqual(historyEventTypes.count, eventsBefore + 2)
    }

    // MARK: Basal profile

    /// Priming and the profile can arrive in either order; the pump is ready once it has both.
    func testPrimedPumpBecomesReadyWhenTheProfileCompletesLater() {
        let fresh = MockInsulinDeliveryPump(gattServer: server, messageQueue: queue)   // no profile, waiting
        defer { fresh.deliveryTimer?.invalidate() }
        fresh.status.reservoirPrimed(5)
        XCTAssertEqual(fresh.operationalState, .waiting)
        fresh.updateBasalProfile(basalSegment: BasalSegment(index: 1, rate: 1, duration: .hours(12)))
        XCTAssertEqual(fresh.operationalState, .waiting)   // half a day is not a profile yet
        fresh.updateBasalProfile(basalSegment: BasalSegment(index: 2, rate: 1, duration: .hours(12)))
        XCTAssertEqual(fresh.operationalState, .ready)
    }

    /// Activation is a state change the host must hear about: before, the flag sat outside the status
    /// comparison and the HUD never learned the profile had been activated.
    func testActivatingTheProfileReportsToTheDelegate() {
        final class Spy: MockInsulinDeliveryPumpDelegate {
            var activatedSeen = false
            func mockPumpDidUpdate(_ pump: MockInsulinDeliveryPump) { activatedSeen = activatedSeen || pump.basalRateProfileActivated }
        }
        pump.status.basalRateProfileActivated = false
        let spy = Spy()
        pump.delegate = spy
        pump.activateBasalRateProfile()
        XCTAssertTrue(pump.basalRateProfileActivated)
        XCTAssertTrue(spy.activatedSeen)
    }

    /// Invalidating the key drops the session, and every delegate update during it must already say so:
    /// the host mirrors the flag on each update and used to catch a stale "established" one line early.
    func testInvalidateKeyReportsSecurityDroppedToTheDelegate() {
        final class Spy: MockInsulinDeliveryPumpDelegate {
            var updates = 0
            var establishedSeen = false
            func mockPumpDidUpdate(_ pump: MockInsulinDeliveryPump) {
                updates += 1
                establishedSeen = establishedSeen || pump.authorizationStatusCharacteristic.isSecurityEstablished
            }
        }
        pump.sharedKeyData = Data(repeating: 0xAB, count: 16)
        pump.isSecurityEstablished = true
        let spy = Spy()
        pump.delegate = spy

        pump.invalidateKey()

        XCTAssertNil(pump.sharedKeyData)
        XCTAssertFalse(pump.isSecurityEstablished)
        XCTAssertNil(pump.currentKeyID)
        XCTAssertGreaterThan(spy.updates, 0)
        XCTAssertFalse(spy.establishedSeen)
    }

    func testBasalProfileBlockZeroIsIgnored() {
        pump.resetBasalProfile()
        pump.updateBasalProfile(basalSegment: BasalSegment(index: 0, rate: 1, duration: .hours(24)))
        XCTAssertTrue(pump.basalProfile.isEmpty)
        pump.updateBasalProfile(basalSegment: BasalSegment(index: 1, rate: 1, duration: .hours(24)))
        XCTAssertEqual(pump.basalProfile.count, 1)
    }

    // MARK: Response override

    /// A fast bolus request as a controller sends it: opcode, flags, type, fast amount, extended amount, duration.
    private func setBolusRequest(_ amount: Double) -> Data {
        var request = Data(IDCommandControlPointOpcode.setBolus.rawValue)
        request.append(UInt8(0))
        request.append(BolusType.fast.rawValue)
        request.append(amount.sfloat)
        request.append(0.0.sfloat)
        request.append(UInt16(0))
        return request
    }

    private var queuedCommandIndications: [Data] {
        queue.items
            .filter { $0.uuid == InsulinDeliveryCharacteristicUUID.commandControlPoint.cbUUID }
            .map(\.value)
    }

    /// Response codes among the queued command indications. Successful Set Bolus and Get Max Bolus answers
    /// are value responses, not response codes, so they do not appear here.
    private var queuedCommandResponseCodes: [IDCommandControlPointResponseCode] {
        queuedCommandIndications
            .filter { $0.count >= 5 && $0[$0.startIndex...].to(UInt16.self) == IDCommandControlPointOpcode.responseCode.rawValue }
            .compactMap { IDCommandControlPointResponseCode(rawValue: $0[$0.startIndex.advanced(by: 4)]) }
    }

    func testNormalOverrideLeavesTheCommandAlone() {
        XCTAssertEqual(pump.commandControlPoint.onWrite(setBolusRequest(2)), .success)
        XCTAssertTrue(pump.isBolusActive)
        XCTAssertEqual(queuedCommandIndications.count, 1)   // the Set Bolus Response with the bolus ID
        XCTAssertTrue(queuedCommandResponseCodes.isEmpty)
    }

    func testRefuseAnswersProcedureNotApplicableWithoutExecuting() {
        pump.commandResponseOverride = .refuse
        XCTAssertEqual(pump.commandControlPoint.onWrite(setBolusRequest(2)), .success)
        XCTAssertFalse(pump.isBolusActive)
        XCTAssertEqual(queuedCommandResponseCodes, [.procedureNotApplicable])
    }

    func testFailAnswersProcedureNotCompletedWithoutExecuting() {
        pump.commandResponseOverride = .fail
        XCTAssertEqual(pump.commandControlPoint.onWrite(setBolusRequest(2)), .success)
        XCTAssertFalse(pump.isBolusActive)
        XCTAssertEqual(queuedCommandResponseCodes, [.procedureNotCompleted])
    }

    func testUncertainExecutedRunsTheCommandAndWithholdsTheAnswer() {
        pump.commandResponseOverride = .uncertainExecuted
        XCTAssertEqual(pump.commandControlPoint.onWrite(setBolusRequest(2)), .success)   // the write itself is accepted
        XCTAssertTrue(pump.isBolusActive)
        XCTAssertTrue(queuedCommandResponseCodes.isEmpty)
    }

    func testUncertainNotExecutedDropsTheCommandSilently() {
        pump.commandResponseOverride = .uncertainNotExecuted
        XCTAssertEqual(pump.commandControlPoint.onWrite(setBolusRequest(2)), .success)
        XCTAssertFalse(pump.isBolusActive)
        XCTAssertTrue(queuedCommandResponseCodes.isEmpty)
    }

    /// The override is about delivery; a template query under Refuse still gets its real answer.
    func testOverrideLeavesNonDeliveryProceduresAlone() {
        pump.commandResponseOverride = .refuse
        XCTAssertEqual(pump.commandControlPoint.onWrite(Data(IDCommandControlPointOpcode.getMaxBolusAmount.rawValue)), .success)
        XCTAssertEqual(queuedCommandIndications.count, 1)   // answered with the value, not refused
        XCTAssertTrue(queuedCommandResponseCodes.isEmpty)
    }

    // MARK: Command receipt after reconnection

    private var lastRecordNumber: RecordNumber {
        pump.recordAccessControlPoint.storedHistoryEvents.last?.recordNumber ?? 0
    }

    /// The link drops and comes back: indications still queued for the old link are lost with it, and the
    /// controller subscribes again to what it needs to catch up.
    private func reconnect() {
        queue.emptyQueue()
        server.subscribed = [
            InsulinDeliveryCharacteristicUUID.statusReaderControlPoint.cbUUID,
            InsulinDeliveryCharacteristicUUID.recordAccessControlPoint.cbUUID,
            InsulinDeliveryCharacteristicUUID.historyData.cbUUID
        ]
    }

    /// Get Active Bolus IDs as a controller asks it, decoded from the indicated response.
    private func activeBolusIDsReportedByTheStatusReader() -> [BolusID] {
        XCTAssertEqual(pump.statusReaderControlPoint.onWrite(Data(IDStatusReaderOpcode.getActiveBolusIDs.rawValue)), .success)
        guard let response = queue.items.last(where: { $0.uuid == InsulinDeliveryCharacteristicUUID.statusReaderControlPoint.cbUUID })?.value,
              response.count >= 3,
              response[response.startIndex...].to(UInt16.self) == IDStatusReaderOpcode.getActiveBolusIDsResponse.rawValue
        else {
            XCTFail("no Get Active Bolus IDs response")
            return []
        }
        let count = Int(response[response.startIndex.advanced(by: 2)])
        return (0..<count).map { response[response.startIndex.advanced(by: 3 + $0 * 2)...].to(BolusID.self) }
    }

    /// Report Stored Records for everything after the last record the controller saw, as it would catch up
    /// on history once the link is back; returns the types of the events the pump indicates.
    private func historyEventTypes(after recordNumber: RecordNumber) -> [IDHistoryEventType] {
        var request = Data(IDRACPOpcode.reportStoredRecords.rawValue)
        request.append(IDRACPOperator.greaterThanOrEqualTo.rawValue)
        request.append(IDRACPFilterType.recordNumber.rawValue)
        request.append(recordNumber + 1)
        XCTAssertEqual(pump.recordAccessControlPoint.onWrite(request), .success)
        return queue.items
            .filter { $0.uuid == InsulinDeliveryCharacteristicUUID.historyData.cbUUID }
            .map { IDHistoryEventType(rawValue: $0.value[$0.value.startIndex...].to(UInt16.self)) }
    }

    /// A controller that got no answer reconnects and asks the pump what happened: the Status Reader and
    /// the history both show the bolus landed.
    func testUncertainExecutedBolusIsVisibleAfterReconnection() {
        let lastRecordSeen = lastRecordNumber
        pump.commandResponseOverride = .uncertainExecuted
        XCTAssertEqual(pump.commandControlPoint.onWrite(setBolusRequest(2)), .success)
        XCTAssertTrue(queuedCommandIndications.isEmpty)   // nothing came back before the link dropped

        reconnect()
        XCTAssertEqual(activeBolusIDsReportedByTheStatusReader().count, 1)
        XCTAssertEqual(historyEventTypes(after: lastRecordSeen), [.bolusProgrammedPart1, .bolusProgrammedPart2])
    }

    /// The same silence, but the pump never ran the command: both queries come back empty, so the controller
    /// can safely send it again.
    func testUncertainNotExecutedBolusLeavesNoTraceAfterReconnection() {
        let lastRecordSeen = lastRecordNumber
        pump.commandResponseOverride = .uncertainNotExecuted
        XCTAssertEqual(pump.commandControlPoint.onWrite(setBolusRequest(2)), .success)
        XCTAssertTrue(queuedCommandIndications.isEmpty)

        reconnect()
        XCTAssertTrue(activeBolusIDsReportedByTheStatusReader().isEmpty)
        XCTAssertTrue(historyEventTypes(after: lastRecordSeen).isEmpty)
    }

    // MARK: RACP busy rule

    private func racpRequest(_ opcode: IDRACPOpcode, operator racpOperator: IDRACPOperator) -> Data {
        var request = Data(opcode.rawValue)
        request.append(racpOperator.rawValue)
        return request
    }

    /// A Status Changed indication waiting in the queue used to make the RACP refuse every query.
    func testPendingIndicationsForOtherCharacteristicsDoNotBlockAHistoryQuery() {
        queue.emptyQueue()
        queue.addQueueItem(UUIDValuePair(uuid: InsulinDeliveryCharacteristicUUID.statusChanged.cbUUID, value: Data([0, 0])))
        XCTAssertEqual(pump.recordAccessControlPoint.onWrite(racpRequest(.reportNumberOfStoredRecords, operator: .allRecords)), .success)
    }

    func testAReportStillBeingIndicatedBlocksTheNextQueryUntilAborted() {
        queue.emptyQueue()
        server.subscribed.insert(InsulinDeliveryCharacteristicUUID.historyData.cbUUID)
        XCTAssertEqual(pump.recordAccessControlPoint.onWrite(racpRequest(.reportStoredRecords, operator: .allRecords)), .success)
        XCTAssertTrue(queue.items.contains { $0.uuid == InsulinDeliveryCharacteristicUUID.historyData.cbUUID })

        XCTAssertEqual(pump.recordAccessControlPoint.onWrite(racpRequest(.reportNumberOfStoredRecords, operator: .allRecords)), .procedureAlreadyInProgress)
        XCTAssertEqual(pump.recordAccessControlPoint.onWrite(racpRequest(.abortOperation, operator: .nullOperator)), .success)

        queue.emptyQueue()   // the indications have gone out
        XCTAssertEqual(pump.recordAccessControlPoint.onWrite(racpRequest(.reportNumberOfStoredRecords, operator: .allRecords)), .success)
    }

    // MARK: Event log

    private var storedEvents: [PumpHistoryEvent] { pump.recordAccessControlPoint.storedHistoryEvents }

    private func eventTypes(after count: Int) -> [IDHistoryEventType] {
        Array(historyEventTypes.dropFirst(count))
    }

    /// A bolus that reaches its programmed amount is recorded as delivered, with that reason, by whichever
    /// accounting pass notices; before, only a cancelled bolus ever got a Bolus Delivered event.
    func testBolusThatRunsToCompletionIsRecordedAsDelivered() throws {
        let bolus = pump.status.setBolus(1, at: Date().addingTimeInterval(-.minutes(5)))   // long done at 2.5 U/min
        let eventsBefore = storedEvents.count

        pump.runDeliveryAccounting()

        XCTAssertEqual(eventTypes(after: eventsBefore), [.bolusDeliveredPart1, .bolusDeliveredPart2])
        let part1 = try XCTUnwrap(storedEvents[eventsBefore] as? BolusDeliveredPart1HistoryEvent)
        XCTAssertEqual(part1.bolusID, bolus.id)
        XCTAssertEqual(part1.fastAmount, 1)
        let part2 = try XCTUnwrap(storedEvents[eventsBefore + 1] as? BolusDeliveredPart2HistoryEvent)
        XCTAssertEqual(part2.endReason, .programmedAmountDelivered)
        XCTAssertFalse(pump.isBolusActive)
    }

    func testPrimeThatRunsToCompletionIsRecorded() throws {
        let fresh = MockInsulinDeliveryPump(gattServer: server, messageQueue: queue)   // no profile, so it ends waiting
        defer { fresh.deliveryTimer?.invalidate() }
        fresh.status.startPriming(2, at: Date().addingTimeInterval(-.minutes(5)))
        let eventsBefore = fresh.recordAccessControlPoint.storedHistoryEvents.count

        fresh.runDeliveryAccounting()

        let added = Array(fresh.recordAccessControlPoint.storedHistoryEvents.dropFirst(eventsBefore))
        XCTAssertEqual(added.map(\.type), [.primingDone, .operationalStateChanged])
        let done = try XCTUnwrap(added.first as? PrimingDoneHistoryEvent)
        XCTAssertEqual(done.deliveredAmount, 2)
        XCTAssertEqual(done.terminationReason, .programmedAmountReached)
        let state = try XCTUnwrap(added.last as? OperationalStateChangedHistoryEvent)
        XCTAssertEqual(state.oldState, .priming)
        XCTAssertEqual(state.newState, .waiting)
    }

    func testStartingAPrimeRecordsTheOperationalStateChange() {
        XCTAssertTrue(pump.setTherapyControlState(.stop))
        let eventsBefore = storedEvents.count
        XCTAssertTrue(pump.startPriming(1))
        XCTAssertEqual(eventTypes(after: eventsBefore), [.primingStarted, .operationalStateChanged])
    }

    func testAnnunciationIsRecordedInBothParts() {
        let eventsBefore = storedEvents.count
        pump.issueGeneralAnnunciation(annunciationType: .tempBasalCanceled)
        XCTAssertEqual(eventTypes(after: eventsBefore), [.annunciationStatusChangedPart1, .annunciationStatusChangedPart2])
    }

    func testMaxBolusChangeRecordsTheOldAndNewAmounts() throws {
        let old = pump.maxBolusAmount
        pump.setMaxBolusAmount(old + 5)
        let event = try XCTUnwrap(storedEvents.last as? MaxBolusAmountChangedHistoryEvent)
        XCTAssertEqual(event.oldAmount, old)
        XCTAssertEqual(event.newAmount, old + 5)
    }

    func testReservoirEventsOnFillAndOnReachingTheWarningLevel() throws {
        pump.updateInitialReservoirFillLevel(50)
        var event = try XCTUnwrap(storedEvents.last as? ReservoirRemainingAmountChangedHistoryEvent)
        XCTAssertEqual(event.remainingAmount, 50)

        // A finished bolus takes the level below the warning threshold (25 U by default) on the next pass.
        pump.updateInitialReservoirFillLevel(27)
        _ = pump.status.setBolus(3, at: Date().addingTimeInterval(-.minutes(5)))
        let eventsBefore = storedEvents.count
        pump.runDeliveryAccounting()
        XCTAssertEqual(eventTypes(after: eventsBefore), [.bolusDeliveredPart1, .bolusDeliveredPart2, .reservoirRemainingAmountChanged])
        event = try XCTUnwrap(storedEvents.last as? ReservoirRemainingAmountChangedHistoryEvent)
        XCTAssertEqual(event.remainingAmount, 24, accuracy: 0.2)   // a sliver of basal has accrued, and SFLOAT keeps one decimal

        // Staying below it is not a change.
        pump.runDeliveryAccounting()
        XCTAssertEqual(storedEvents.count, eventsBefore + 3)
    }

    func testChangingARunningTempBasalIsRecordedAsAChange() throws {
        XCTAssertTrue(pump.setTempBasal(rate: 1.5, duration: .minutes(30), deliveryContext: .aidController, now: Date(), changeTempBasal: false))
        let eventsBefore = storedEvents.count
        XCTAssertTrue(pump.setTempBasal(rate: 2, duration: .minutes(60), deliveryContext: .aidController, now: Date(), changeTempBasal: true))
        XCTAssertEqual(eventTypes(after: eventsBefore), [.tempBasalRateAdjustmentChanged, .deliveredBasalRateChanged])
        let change = try XCTUnwrap(storedEvents[eventsBefore] as? TempBasalAdjustmentChangedHistoryEvent)
        XCTAssertEqual(change.rate, 2)
    }

    /// A controller setting the time leaves a Reference Time event with the new time, and the history is
    /// re-anchored there so later offsets count from the change.
    func testProposedTimeUpdateRecordsAReferenceTime() throws {
        let newTime = Date(timeIntervalSince1970: 1_800_000_000)   // whole seconds; the event has no fractions
        let timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: -5 * 3600))
        var request = Data(DTControlPointOpcode.proposeTimeUpdate.rawValue)
        request.append(TimeUpdateFlags([.utcAligned, .epochYear2000]).rawValue)
        request.append(newTime.baseTimeInSecondsFromEpoch2000)
        request.append(timeZone.gattTimeZoneOffset(for: newTime))
        request.append(DSTOffset.standardTime.rawValue)
        request.append(BluetoothCommonKit.TimeSource.manual.rawValue)
        request.append(UInt8(255))

        XCTAssertNotNil(pump.respondToDeviceTimeControlPoint(request))

        let event = try XCTUnwrap(storedEvents.last as? ReferenceTimeHistoryEvent)
        XCTAssertEqual(event.recordingReason, .setDateTime)
        XCTAssertEqual(event.date(using: timeZone), newTime)
        XCTAssertEqual(event.timeZone?.secondsFromGMT(), -5 * 3600)
        XCTAssertEqual(pump.recordAccessControlPoint.referenceTime.timeIntervalSinceNow, 0, accuracy: 1)
    }

    func testOtherDeviceTimeRequestsRecordNothing() {
        let eventsBefore = storedEvents.count
        _ = pump.respondToDeviceTimeControlPoint(Data(DTControlPointOpcode.retrieveActiveTimeAdjustments.rawValue))
        XCTAssertEqual(storedEvents.count, eventsBefore)
    }

    /// The event used to be written without its flags byte, so a reader took the old rate for the flags.
    func testDeliveredBasalRateChangedEventRoundTrips() {
        let eventData = DeliveredBasalRateChangedHistoryEvent.createEventData(oldRate: 1, newRate: 2.5)
        let event = DeliveredBasalRateChangedHistoryEvent(recordNumber: 1, relativeOffset: 0, eventData: eventData)
        XCTAssertEqual(event.oldRate, 1)
        XCTAssertEqual(event.newRate, 2.5)
    }

    // MARK: Power cycle

    /// A pump that went off mid-bolus comes back with the bolus ended at the power-off moment, recorded as
    /// aborted, and the basal schedule resuming from now rather than charging the time it was off.
    func testPowerCycleEndsTheBolusAtPowerOffAndDoesNotChargeTheGap() throws {
        let tenMinutesAgo = Date().addingTimeInterval(-.minutes(10))
        var status = MockInsulinDeliveryPumpStatus.withBasalProfile
        status.pumpState.deviceInformation?.pumpOperationalState = .ready
        status.pumpState.deviceInformation?.therapyControlState = .run
        status.basalRateProfileActivated = true
        status.startInsulinDelivery(at: tenMinutesAgo.addingTimeInterval(-.minutes(1)))
        _ = status.setBolus(5, at: tenMinutesAgo.addingTimeInterval(-30))   // 30 s in at 2.5 U/min: 1.25 U delivered when it went off
        status.updateDelivery(until: tenMinutesAgo)   // the last accounting before power-off
        let basalBefore = status.basalDelivered

        // Through the persisted form, as the host does it.
        let restored = try XCTUnwrap(MockInsulinDeliveryPumpStatus(rawValue: status.rawValue))
        let revived = MockInsulinDeliveryPump(gattServer: server, messageQueue: queue, status: restored)
        defer { revived.deliveryTimer?.invalidate() }
        let eventsBefore = revived.recordAccessControlPoint.storedHistoryEvents.count

        revived.resumeAfterPowerCycle()

        XCTAssertFalse(revived.isBolusActive)
        let added = revived.recordAccessControlPoint.storedHistoryEvents.dropFirst(eventsBefore)
        XCTAssertEqual(added.map(\.type), [.bolusDeliveredPart1, .bolusDeliveredPart2])
        let part1 = try XCTUnwrap(added.first as? BolusDeliveredPart1HistoryEvent)
        XCTAssertEqual(part1.fastAmount, 1.25, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(added.last as? BolusDeliveredPart2HistoryEvent).endReason, .errorAbort)
        XCTAssertEqual(revived.therapyState, .run)
        XCTAssertTrue(revived.basalRateProfileActivated)
        revived.runDeliveryAccounting()
        XCTAssertEqual(revived.status.basalDelivered, basalBefore, accuracy: 0.01, "the ten minutes off were not delivered")
    }

    func testPowerCycleDropsAPrimeAndAStandbyFault() throws {
        let fresh = MockInsulinDeliveryPump(gattServer: server, messageQueue: queue)
        defer { fresh.deliveryTimer?.invalidate() }
        fresh.status.startPriming(2)
        let restored = try XCTUnwrap(MockInsulinDeliveryPumpStatus(rawValue: fresh.persistedState))
        let revived = MockInsulinDeliveryPump(gattServer: server, messageQueue: queue, status: restored)
        defer { revived.deliveryTimer?.invalidate() }
        revived.resumeAfterPowerCycle()
        XCTAssertNil(revived.status.priming)
        XCTAssertEqual(revived.operationalState, .waiting)
    }

    // MARK: Internal failure

    /// A failure while connected: delivery stops with its history, the pump drops to Standby and says why, and
    /// a controller cannot run therapy or prime until the fault is cleared.
    func testDeviceFaultStopsDeliveryAndRefusesCommandsUntilCleared() throws {
        _ = pump.setBolus(2, activationType: .manualBolus)
        let eventsBefore = storedEvents.count

        pump.failDevice(with: .mechanicalIssue)

        XCTAssertEqual(pump.deviceFault, .mechanicalIssue)
        XCTAssertEqual(pump.operationalState, .standby)
        XCTAssertEqual(pump.therapyState, .stop)
        XCTAssertFalse(pump.isBolusActive)
        let added = eventTypes(after: eventsBefore)
        XCTAssertTrue(added.contains(.bolusDeliveredPart1), "the bolus ended in the history")
        XCTAssertTrue(added.contains(.therapyControlStateChanged))
        XCTAssertTrue(added.contains(.operationalStateChanged))
        XCTAssertTrue(added.contains(.annunciationStatusChangedPart1))
        XCTAssertEqual(pump.status.currentAnnunciation?.type, .mechanicalIssue)

        XCTAssertFalse(pump.setTherapyControlState(.run), "a pump in Standby cannot run")
        XCTAssertFalse(pump.startPriming(1), "nor prime")

        pump.clearDeviceFault()
        XCTAssertNil(pump.deviceFault)
        XCTAssertEqual(pump.operationalState, .ready, "back where it was before the fault")
        XCTAssertEqual(pump.therapyState, .stop, "recovery does not restart therapy by itself")
        XCTAssertTrue(pump.setTherapyControlState(.run))
    }

    func testClearingAFaultOnAnUnpreparedPumpLeavesItWaiting() {
        let fresh = MockInsulinDeliveryPump(gattServer: server, messageQueue: queue)   // no profile, no prime
        defer { fresh.deliveryTimer?.invalidate() }
        fresh.failDevice()
        XCTAssertEqual(fresh.deviceFault, .systemIssue)
        XCTAssertEqual(fresh.operationalState, .standby)
        fresh.clearDeviceFault()
        XCTAssertEqual(fresh.operationalState, .waiting)
    }

    func testFailingTwiceAndClearingTwiceAreNoOps() {
        let eventsBefore = storedEvents.count
        pump.failDevice()
        let afterFirst = storedEvents.count
        pump.failDevice(with: .occlusionDetected)
        XCTAssertEqual(storedEvents.count, afterFirst)
        XCTAssertEqual(pump.deviceFault, .systemIssue, "the first fault stands")
        pump.clearDeviceFault()
        let afterClear = storedEvents.count
        pump.clearDeviceFault()
        XCTAssertEqual(storedEvents.count, afterClear)
        XCTAssertGreaterThan(afterClear, eventsBefore)
    }

    // MARK: Reservoir

    /// The reservoir level a Status payload carries: therapy state, operational state, then the SFLOAT.
    private func reservoirLevel(in status: Data) -> Double {
        Data(status[status.startIndex.advanced(by: 2)...].to(SFLOAT.self)).sfloatToDouble()
    }

    /// A tester can make one Status report an impossible level; the next one is honest again.
    func testReservoirLevelOverrideIsReportedOnce() {
        server.subscribed.insert(InsulinDeliveryCharacteristicUUID.status.cbUUID)
        pump.reportReservoirLevelOnce(-1)

        let indicated = queue.items.last { $0.uuid == InsulinDeliveryCharacteristicUUID.status.cbUUID }
        XCTAssertEqual(indicated.map { reservoirLevel(in: $0.value) }, -1)
        XCTAssertNil(pump.pendingReservoirLevelOverride)
        XCTAssertEqual(reservoirLevel(in: pump.statusCharacteristic.createData()), pump.reservoirRemaining, accuracy: 0.1)
    }

    func testReservoirLevelOverrideWaitsForAReadWhenNobodyIsSubscribed() {
        pump.reportReservoirLevelOnce(999)
        XCTAssertEqual(pump.pendingReservoirLevelOverride, 999)   // the indication was dropped, the value is kept
        XCTAssertEqual(reservoirLevel(in: pump.statusCharacteristic.createData()), 999)
        XCTAssertNil(pump.pendingReservoirLevelOverride)
    }

    /// The pump's own timer indicates Status whenever the reservoir moves; with nobody subscribed that must not
    /// spend the tester's value, or the controller's next read would get the real level after all.
    func testTimerDrivenStatusIndicationWithoutASubscriberLeavesTheOverrideAlone() {
        pump.pendingReservoirLevelOverride = -1
        pump.statusCharacteristic.triggerIndication()
        XCTAssertEqual(pump.pendingReservoirLevelOverride, -1)
        XCTAssertTrue(queue.items.isEmpty)
    }

    /// A stale reservoir event sits in the past relative to the events around it, but never before the Reference Time.
    func testStaleReservoirEventIsBackdatedAndClampedAtTheReferenceTime() throws {
        pump.updateInitialReservoirFillLevel(50)   // a current event to compare against
        let current = try XCTUnwrap(storedEvents.last)

        pump.recordReservoirLevelEvent(-1, backdatedBy: .minutes(30))
        let stale = try XCTUnwrap(storedEvents.last as? ReservoirRemainingAmountChangedHistoryEvent)
        XCTAssertEqual(stale.remainingAmount, -1)
        XCTAssertEqual(stale.relativeOffset, 0, "the pump was just created, so 30 minutes back lands on the Reference Time")
        XCTAssertLessThanOrEqual(stale.relativeOffset, current.relativeOffset)
        XCTAssertGreaterThan(stale.recordNumber, current.recordNumber, "record numbers still only go up")
    }

    func testBackdatingIsRelativeToNow() throws {
        pump.recordReservoirLevelEvent(10, backdatedBy: 0)
        let now = try XCTUnwrap(storedEvents.last)
        XCTAssertEqual(now.relativeOffset, abs(pump.recordAccessControlPoint.referenceTime.timeIntervalSinceNow), accuracy: 1)
    }

    func testReservoirFillLevelKeepsItsFraction() {
        pump.updateInitialReservoirFillLevel(180.4)
        XCTAssertEqual(pump.status.initialReservoirLevel, 180.4)
        XCTAssertEqual(pump.reservoirRemaining, 180.4)
    }
}
