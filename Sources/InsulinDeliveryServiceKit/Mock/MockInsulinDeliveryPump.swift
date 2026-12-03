//
//  MockInsulinDeliveryPump.swift
//  InsulinDeliveryServiceKit
//
//  Created by Nathaniel Hamming on 2025-04-07.
//  Copyright © 2025 Tidepool Project. All rights reserved.
//

import CoreBluetooth
import BluetoothCommonKit

public protocol MockInsulinDeliveryPumpDelegate: AnyObject {
    func mockPumpDidUpdate(_ pump: MockInsulinDeliveryPump)
}

open class MockInsulinDeliveryPump {
    let gattServer: GATTService
    public weak var delegate: MockInsulinDeliveryPumpDelegate?
    let messageQueue: MessagingQueue
    
    // characteristics
    public var featureCharacteristic: IDFeatureCharacteristic
    public var statusCharacteristic: IDStatusCharacteristic
    public var statusChangedCharacteristic: IDStatusChangedCharacteristic
    public var annunciationStatusCharacteristic: IDAnnunciationStatusCharacteristic
    public var statusReaderControlPoint: IDStatusReaderControlPointCharacteristic
    public var commandControlPoint: IDCommandControlPointCharacteristic
    public var recordAccessControlPoint: IDRecordAccessControlPointCharacteristic
    public var batteryLevelCharacteristic: BatteryLevelCharacteristic
    public var deviceInformationCharacteristics: DeviceInformationCharacteristics
    public var deviceTimeFeatureCharacteristic: DTFeaturesCharacteristic
    public var deviceTimeParameterCharacteristic: DTParametersCharacteristic
    public var deviceTimeCharacteristic: DeviceTimeCharacteristic
    public var deviceTimeControlPoint: DTControlPointCharacteristic
    public var alertLevelCharacteristic: AlertLevelCharacteristic
    public var authorizationStatusCharacteristic: ACStatusCharacteristic
    public var authorizationControlPoint: ACControlPointCharacteristic
    public var authorizationDataCharacteristic: ACDataCharacteristic
    
    var characteristicsInsulinDelivery: [CallbackCharacteristic] = []
    var characteristicsBattery: [CallbackCharacteristic] = []
    var characteristicsDeviceInformation: [CallbackCharacteristic] = []
    var characteristicsDeviceTime: [CallbackCharacteristic] = []
    var characteristicsImmediateAlert: [CallbackCharacteristic] = []
    var characteristicsAuthorizationControl: [CallbackCharacteristic] = []
    
    var status: MockInsulinDeliveryPumpStatus {
        didSet {
            if oldValue != status {
                delegate?.mockPumpDidUpdate(self)
            }
        }
    }
    
    var deliveryTimer: Timer?
    
    public var isPumpBehaviourEnabled: Bool = true
    
    public var isAuthorizationControlEnabled: Bool = false
    var isSecurityEstablished: Bool {
        get {
            authorizationStatusCharacteristic.isSecurityEstablished
        }
        set {
            authorizationStatusCharacteristic.isSecurityEstablished = newValue
        }
    }
    public var securityManager: SecurityManager
    // A host persisting the pairing stores the key with the security manager configuration, so every change is reported.
    public var sharedKeyData: Data? {
        didSet {
            guard oldValue != sharedKeyData else { return }
            delegate?.mockPumpDidUpdate(self)
        }
    }

    var restrictionMapID: RestrictionMapID = 1
    var securityConfigurationID: SecurityConfigurationID = 1
    public var ecdhKeyID: KeyID {
        securityManager.configuration.ecdhKeyID
    }
    
    public var algorithmKeyID: KeyID {
        securityManager.configuration.algorithmKeyID
    }
    
    open class func createWritableCharacteristic<T: WritableCharacteristic>(of type: T.Type, messageQueue: MessagingQueue) -> T {
        T(messageQueue: messageQueue)
    }
    
    open class func createReadableCharacteristic<T: ReadableCharacteristic>(of type: T.Type, messageQueue: MessagingQueue) -> T {
        T(messageQueue: messageQueue)
    }
    
    open class func createIndicativeCharacteristic<T: IndicativeCharacertistic>(of type: T.Type, messageQueue: MessagingQueue) -> T {
        T(messageQueue: messageQueue)
    }
    
    public init(gattServer: GATTService,
                messageQueue: MessagingQueue,
                status: MockInsulinDeliveryPumpStatus? = nil)
    {
        let status = status ?? MockInsulinDeliveryPumpStatus.withoutBasalProfile
        self.gattServer = gattServer
        self.messageQueue = messageQueue
        self.status = status
        self.securityManager = SecurityManager()
        securityManager.configuration.oobRandomNumber = "42".data(using: .utf8)!
        let maxRequesSize = 19
        
        featureCharacteristic = Self.createReadableCharacteristic(of: IDFeatureCharacteristic.self, messageQueue: messageQueue)
        statusCharacteristic = Self.createReadableCharacteristic(of: IDStatusCharacteristic.self, messageQueue: messageQueue)
        statusChangedCharacteristic = Self.createReadableCharacteristic(of: IDStatusChangedCharacteristic.self, messageQueue: messageQueue)
        annunciationStatusCharacteristic = Self.createReadableCharacteristic(of: IDAnnunciationStatusCharacteristic.self, messageQueue: messageQueue)
        statusReaderControlPoint = Self.createWritableCharacteristic(of: IDStatusReaderControlPointCharacteristic.self, messageQueue: messageQueue)
        statusReaderControlPoint.statusChangedCharacteristic = statusChangedCharacteristic
        
        let historyDataCharacteristic = Self.createIndicativeCharacteristic(of: IDHistoryDataCharacteristic.self, messageQueue: messageQueue)
        recordAccessControlPoint = Self.createWritableCharacteristic(of: IDRecordAccessControlPointCharacteristic.self, messageQueue: messageQueue)
        recordAccessControlPoint.historyDataCharacteristic = historyDataCharacteristic
        
        let commandDataCharacteristic = Self.createIndicativeCharacteristic(of: IDCommandDataCharacteristic.self, messageQueue: messageQueue)
        commandControlPoint = Self.createWritableCharacteristic(of: IDCommandControlPointCharacteristic.self, messageQueue: messageQueue)
        commandControlPoint.idCommandDataCharacteristic = commandDataCharacteristic
        
        batteryLevelCharacteristic = Self.createReadableCharacteristic(of: BatteryLevelCharacteristic.self, messageQueue: messageQueue)
        deviceInformationCharacteristics = DeviceInformationCharacteristics(messageQueue: messageQueue)
        
        deviceTimeFeatureCharacteristic = Self.createReadableCharacteristic(of: DTFeaturesCharacteristic.self, messageQueue: messageQueue)
        deviceTimeParameterCharacteristic = Self.createReadableCharacteristic(of: DTParametersCharacteristic.self, messageQueue: messageQueue)
        deviceTimeCharacteristic = Self.createReadableCharacteristic(of: DeviceTimeCharacteristic.self, messageQueue: messageQueue)
        deviceTimeControlPoint = Self.createWritableCharacteristic(of: DTControlPointCharacteristic.self, messageQueue: messageQueue)
        
        alertLevelCharacteristic = Self.createWritableCharacteristic(of: AlertLevelCharacteristic.self, messageQueue: messageQueue)
        
        authorizationStatusCharacteristic = Self.createReadableCharacteristic(of: ACStatusCharacteristic.self, messageQueue: messageQueue)
        authorizationControlPoint = Self.createWritableCharacteristic(of: ACControlPointCharacteristic.self, messageQueue: messageQueue)
        authorizationControlPoint.securityManager = securityManager
        authorizationControlPoint.maxRequestSize = maxRequesSize
        authorizationDataCharacteristic = Self.createWritableCharacteristic(of: ACDataCharacteristic.self, messageQueue: messageQueue)
        authorizationDataCharacteristic.status = authorizationStatusCharacteristic
        authorizationDataCharacteristic.securityManager = securityManager
        authorizationDataCharacteristic.maxRequestSize = maxRequesSize
        
        featureCharacteristic.e2eDelegate = self
        statusCharacteristic.e2eDelegate = self
        statusCharacteristic.delegate = self
        statusChangedCharacteristic.e2eDelegate = self
        annunciationStatusCharacteristic.e2eDelegate = self
        statusReaderControlPoint.e2eDelegate = self
        statusReaderControlPoint.delegate = self
        commandControlPoint.e2eDelegate = self
        commandControlPoint.delegate = self
        recordAccessControlPoint.e2eDelegate = self
        // A host persisting the history hears about every new event through the delegate.
        recordAccessControlPoint.historyDidChange = { [weak self] in
            guard let self else { return }
            self.delegate?.mockPumpDidUpdate(self)
        }

        deviceTimeFeatureCharacteristic.e2eDelegate = self
        deviceTimeParameterCharacteristic.e2eDelegate = self
        deviceTimeCharacteristic.e2eDelegate = self
        deviceTimeControlPoint.e2eDelegate = self
        
        authorizationControlPoint.delegate = self
        authorizationDataCharacteristic.delegate = self
        
        securityManager.delegate = self
     
        // Insulin Delivery service
        
        let charFeature = CallbackCharacteristic(
            uuid: InsulinDeliveryCharacteristicUUID.features.cbUUID,
            properties: CBCharacteristicProperties.indicate.symmetricDifference(.read),
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.isAuthorizationControlEnabled ? (CBATTError.Code.insufficientAuthorization, Data()) : self.featureCharacteristic.onRead() }
        )
        
        let charStatus = CallbackCharacteristic(
            uuid: InsulinDeliveryCharacteristicUUID.status.cbUUID,
            properties: CBCharacteristicProperties.indicate.symmetricDifference(.read),
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.isAuthorizationControlEnabled ? (CBATTError.Code.insufficientAuthorization, Data()) : self.statusCharacteristic.onRead() }
        )
        
        let charStatusChanged = CallbackCharacteristic(
            uuid: InsulinDeliveryCharacteristicUUID.statusChanged.cbUUID,
            properties: CBCharacteristicProperties.indicate.symmetricDifference(.read),
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.isAuthorizationControlEnabled ? (CBATTError.Code.insufficientAuthorization, Data()) : self.statusChangedCharacteristic.onRead() }
        )

        let charAnnunciationStatus = CallbackCharacteristic(
            uuid: InsulinDeliveryCharacteristicUUID.annunciationStatus.cbUUID,
            properties: CBCharacteristicProperties.indicate.symmetricDifference(.read),
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.isAuthorizationControlEnabled ? (CBATTError.Code.insufficientAuthorization, Data()) : self.annunciationStatusCharacteristic.onRead() }
        )
        
        let charStatuReaderControlPoint = CallbackCharacteristic(
            uuid: InsulinDeliveryCharacteristicUUID.statusReaderControlPoint.cbUUID,
            properties: CBCharacteristicProperties.indicate.symmetricDifference(.write),
            permissions: CBAttributePermissions.writeable,
            _onWrite: { (data, _) in return self.isAuthorizationControlEnabled ? CBATTError.Code.insufficientAuthorization : self.statusReaderControlPoint.onWrite(data) },
            _onRead: { return (CBATTError.Code.readNotPermitted, Data()) }
        )
        
        let charCommandControlPoint = CallbackCharacteristic(
            uuid: InsulinDeliveryCharacteristicUUID.commandControlPoint.cbUUID,
            properties: CBCharacteristicProperties.indicate.symmetricDifference(.write),
            permissions: CBAttributePermissions.writeable,
            _onWrite: { (data, _) in return self.isAuthorizationControlEnabled ? CBATTError.Code.insufficientAuthorization : self.commandControlPoint.onWrite(data) },
            _onRead: { return (CBATTError.Code.readNotPermitted, Data()) }
        )
        
        let charCommandData = CallbackCharacteristic(
            uuid: InsulinDeliveryCharacteristicUUID.commandData.cbUUID,
            properties: CBCharacteristicProperties.notify,
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return (CBATTError.Code.readNotPermitted, Data()) }
        )
        
        let charRACP = CallbackCharacteristic(
            uuid: InsulinDeliveryCharacteristicUUID.recordAccessControlPoint.cbUUID,
            properties: CBCharacteristicProperties.indicate.symmetricDifference(.write),
            permissions: CBAttributePermissions.writeable,
            _onWrite: { (data, _) in return self.isAuthorizationControlEnabled ? CBATTError.Code.insufficientAuthorization : self.recordAccessControlPoint.onWrite(data) },
            _onRead: { return (CBATTError.Code.readNotPermitted, Data()) }
        )

        let charHistoryData = CallbackCharacteristic(
            uuid: InsulinDeliveryCharacteristicUUID.historyData.cbUUID,
            properties: CBCharacteristicProperties.notify,
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return (CBATTError.Code.readNotPermitted, Data()) }
        )

        characteristicsInsulinDelivery = [
            charFeature,
            charStatus,
            charStatusChanged,
            charAnnunciationStatus,
            charStatuReaderControlPoint,
            charCommandControlPoint,
            charCommandData,
            charRACP,
            charHistoryData
        ]

        self.gattServer.createService(InsulinDeliveryCharacteristicUUID.service.cbUUID, primary: true, withCharacteristics: characteristicsInsulinDelivery)
        
        // Battery service

        let charBatteryLevel = CallbackCharacteristic(
            uuid: BatteryCharacteristicUUID.batteryLevel.cbUUID,
            properties: CBCharacteristicProperties.notify.symmetricDifference(.read),
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.batteryLevelCharacteristic.onRead() }
        )

        characteristicsBattery = [
            charBatteryLevel
        ]

        self.gattServer.createService(BatteryCharacteristicUUID.service.cbUUID, primary: true, withCharacteristics: characteristicsBattery)
        
        // Device Information Service

        let charManufacturerName = CallbackCharacteristic(
            uuid: DeviceInfoCharacteristicUUID.manufacturerNameString.cbUUID,
            properties: CBCharacteristicProperties.read,
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.deviceInformationCharacteristics.onReadManufacturerName() }
        )

        let charModelNumber = CallbackCharacteristic(
            uuid: DeviceInfoCharacteristicUUID.modelNumberString.cbUUID,
            properties: CBCharacteristicProperties.read,
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.deviceInformationCharacteristics.onReadModelNumber() }
        )

        let charSerialNumber = CallbackCharacteristic(
            uuid: DeviceInfoCharacteristicUUID.serialNumberString.cbUUID,
            properties: CBCharacteristicProperties.read,
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.deviceInformationCharacteristics.onReadSerialNumber() }
        )

        let charFirmwareRevision = CallbackCharacteristic(
            uuid: DeviceInfoCharacteristicUUID.firmwareRevisionString.cbUUID,
            properties: CBCharacteristicProperties.read,
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.deviceInformationCharacteristics.onReadFirmwareRevision() }
        )

        let charHardwareRevision = CallbackCharacteristic(
            uuid: DeviceInfoCharacteristicUUID.hardwareRevisionString.cbUUID,
            properties: CBCharacteristicProperties.read,
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.deviceInformationCharacteristics.onReadHardwareRevision() }
        )

        let charSoftwareRevision = CallbackCharacteristic(
            uuid: DeviceInfoCharacteristicUUID.softwareRevisionString.cbUUID,
            properties: CBCharacteristicProperties.read,
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.deviceInformationCharacteristics.onReadSoftwareRevision() }
        )

        let charUniqueDeviceIdentifier = CallbackCharacteristic(
            uuid: DeviceInfoCharacteristicUUID.uniqueDeviceIdentifierString.cbUUID,
            properties: CBCharacteristicProperties.read,
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.deviceInformationCharacteristics.onReadUniqueDeviceIdentifier() }
        )

        characteristicsDeviceInformation = [
            charManufacturerName,
            charModelNumber,
            charSerialNumber,
            charFirmwareRevision,
            charHardwareRevision,
            charSoftwareRevision,
            charUniqueDeviceIdentifier
        ]
        
        self.gattServer.createService(DeviceInfoCharacteristicUUID.service.cbUUID, primary: true, withCharacteristics: characteristicsDeviceInformation)
        
        // Device Time
        let charDTFeature = CallbackCharacteristic(
            uuid: DeviceTimeCharacteristicUUID.feature.cbUUID,
            properties: CBCharacteristicProperties.indicate.symmetricDifference(.read),
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.isAuthorizationControlEnabled ? (CBATTError.Code.insufficientAuthorization, Data()) : self.deviceTimeFeatureCharacteristic.onRead() }
        )
        
        let charParameter = CallbackCharacteristic(
            uuid: DeviceTimeCharacteristicUUID.parameters.cbUUID,
            properties: CBCharacteristicProperties.indicate.symmetricDifference(.read),
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.deviceTimeParameterCharacteristic.onRead() }
        )
        
        let charDeviceTime = CallbackCharacteristic(
            uuid: DeviceTimeCharacteristicUUID.deviceTime.cbUUID,
            properties: CBCharacteristicProperties.indicate.symmetricDifference(.read),
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.deviceTimeCharacteristic.onRead() }
        )
        
        let charDeviceTimeControlPoint = CallbackCharacteristic(
            uuid: DeviceTimeCharacteristicUUID.controlPoint.cbUUID,
            properties: CBCharacteristicProperties.indicate.symmetricDifference(.write),
            permissions: CBAttributePermissions.writeable,
            _onWrite: { (data, _) in
                guard !self.isAuthorizationControlEnabled else { return CBATTError.Code.insufficientAuthorization }
                if let data { self.recordTimeUpdateIfProposed(data) }
                return self.deviceTimeControlPoint.onWrite(data)
            },
            _onRead: { return (CBATTError.Code.readNotPermitted, Data()) }
        )
        
        characteristicsDeviceTime = [
            charDTFeature,
            charParameter,
            charDeviceTime,
            charDeviceTimeControlPoint
        ]

        self.gattServer.createService(DeviceTimeCharacteristicUUID.service.cbUUID, primary: true, withCharacteristics: characteristicsDeviceTime)
        
        // Authorization Control
        let charACStatus = CallbackCharacteristic(
            uuid: ACCharacteristicUUID.status.cbUUID,
            properties: CBCharacteristicProperties.indicate.symmetricDifference(.read),
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return self.authorizationStatusCharacteristic.onRead() }
        )
        
        let charACControlPoint = CallbackCharacteristic(
            uuid: ACCharacteristicUUID.controlPoint.cbUUID,
            properties: CBCharacteristicProperties.indicate.symmetricDifference(.write),
            permissions: CBAttributePermissions.writeable,
            _onWrite: { (data, _) in return self.authorizationControlPoint.onWrite(data) },
            _onRead: { return (CBATTError.Code.readNotPermitted, Data()) }
        )
        
        let charACDataIn = CallbackCharacteristic(
            uuid: ACCharacteristicUUID.dataIn.cbUUID,
            properties: CBCharacteristicProperties.write,
            permissions: CBAttributePermissions.writeable,
            _onWrite: { (data, _) in return self.authorizationDataCharacteristic.onWrite(data) },
            _onRead: { return (CBATTError.Code.readNotPermitted, Data()) }
        )
        
        let charACDataOutNotify = CallbackCharacteristic(
            uuid: ACCharacteristicUUID.dataOutNotify.cbUUID,
            properties: CBCharacteristicProperties.notify,
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return (CBATTError.Code.readNotPermitted, Data()) }
        )
        
        let charACDataOutIndicate = CallbackCharacteristic(
            uuid: ACCharacteristicUUID.dataOutIndicate.cbUUID,
            properties: CBCharacteristicProperties.indicate,
            permissions: CBAttributePermissions.readable,
            _onWrite: { (_,_) in return CBATTError.Code.writeNotPermitted },
            _onRead: { return (CBATTError.Code.readNotPermitted, Data()) }
        )
                
        characteristicsAuthorizationControl = [
            charACStatus,
            charACControlPoint,
            charACDataIn,
            charACDataOutNotify,
            charACDataOutIndicate
        ]

        self.gattServer.createService(ACCharacteristicUUID.service.cbUUID, primary: true, withCharacteristics: characteristicsAuthorizationControl)
        
        // Immediate Alert
        let charAlertLevel = CallbackCharacteristic(
            uuid: ImmediateAlertCharacteristicUUID.alertLevel.cbUUID,
            properties: CBCharacteristicProperties.writeWithoutResponse,
            permissions: CBAttributePermissions.writeable,
            _onWrite: { (data, _) in return self.alertLevelCharacteristic.onWrite(data) },
            _onRead: { return (CBATTError.Code.readNotPermitted, Data()) }
        )
        
        characteristicsImmediateAlert = [
            charAlertLevel
        ]
        
        self.gattServer.createService(ImmediateAlertCharacteristicUUID.service.cbUUID, primary: true, withCharacteristics: characteristicsImmediateAlert)
        
        self.gattServer.addService()
        self.gattServer.startAdvertising()
        
        // One-second ticks keep the delivery accounting, and anything watching the pump, close to real time
        // while a bolus or prime runs; the basal accounting still only refreshes every ten seconds.
        deliveryTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            guard self.status.pumpState.deviceInformation?.therapyControlState == .run else {
                guard self.operationalState == .priming else { return }

                // A prime runs with therapy stopped; the accounting finishes it and records the events.
                self.runDeliveryAccounting(onlyIfNeeded: true)
                if self.operationalState != .priming {
                    self.delegate?.mockPumpDidUpdate(self)
                }
                return
            }

            let reservoirRemainingOld = self.status.reservoirRemaining
            let bolusDeliverdOld = self.status.bolusDelivered
            let basalDeliverdOld = self.status.basalDelivered
            let activeBasalRateOld = self.status.activeBasalRate
            let activeBolusDeliveryStatus = self.status.activeBolusDeliveryStatus

            self.runDeliveryAccounting(onlyIfNeeded: true)
            var statusChanges = IDStatusChangedFlag.allZeros
            if reservoirRemainingOld != self.status.reservoirRemaining {
                statusChanges.insert(.reservoirStatusChanged)
            }
            if bolusDeliverdOld != self.status.bolusDelivered {
                statusChanges.insert(.activeBolusStatusChanged)
                statusChanges.insert(.totalDailyInsulinStatusChanged)
            }
            if basalDeliverdOld != self.status.basalDelivered {
                statusChanges.insert(.totalDailyInsulinStatusChanged)
            }
            if activeBasalRateOld != self.status.activeBasalRate {
                statusChanges.insert(.activeBasalRateStatusChanged)
            }
            if activeBolusDeliveryStatus != self.status.activeBolusDeliveryStatus {
                statusChanges.insert(.activeBolusStatusChanged)
            }

            // Progress alone is indicated at the old five-second pace so a bolus does not flood the
            // controller; a bolus starting or ending, or a rate change, still goes out at once.
            let progressOnly = statusChanges.isSubset(of: [.activeBolusStatusChanged, .totalDailyInsulinStatusChanged, .reservoirStatusChanged])
                && activeBolusDeliveryStatus.id == self.status.activeBolusDeliveryStatus.id
                && activeBolusDeliveryStatus.progressState == self.status.activeBolusDeliveryStatus.progressState
            let now = Date()
            if progressOnly, now.timeIntervalSince(self.lastProgressIndication) < 5 {
                return
            }
            if !statusChanges.isEmpty { self.lastProgressIndication = now }
            self.triggerStatusIndications(for: statusChanges)
        }
    }

    /// When progress-only changes were last indicated; see the delivery timer.
    private var lastProgressIndication = Date.distantPast

    /// A reservoir level the next Status value carries instead of the real one, out of range or not: a tester's
    /// fault, consumed by one Status read or indication. Locked because reads arrive on CoreBluetooth's queue.
    private let lockedReservoirOverride = Locked<Double?>(nil)

    /// Storage for `deviceFault`; the accessor lives with the failure methods in the command delegate extension.
    private var currentDeviceFault: AnnunciationType? = nil
    /// Where the pump was before the fault, so clearing it goes back there.
    private var operationalStateBeforeFault: PumpOperationalState = .undetermined

    /// What the accounting can finish on its own, captured before it runs so the history can say so afterwards.
    private struct DeliverySnapshot {
        let tempBasal: UnfinalizedDose?
        let bolus: UnfinalizedDose?
        let activeBolusID: BolusID?
        let priming: UnfinalizedDose?
        let reservoirRemaining: Double
        let operationalState: PumpOperationalState

        init(_ status: MockInsulinDeliveryPumpStatus) {
            tempBasal = status.tempBasal
            bolus = status.bolus
            activeBolusID = status.activeBolusDeliveryStatus.id
            priming = status.priming
            reservoirRemaining = status.reservoirRemaining
            operationalState = status.operationalState
        }
    }

    /// Runs the delivery accounting and records whatever ended inside it. Every path that refreshes delivery
    /// state, the timer and the Status Reader queries alike, goes through here so the history does not depend
    /// on which of them happened to notice.
    func runDeliveryAccounting(onlyIfNeeded: Bool = false) {
        let before = DeliverySnapshot(status)
        if onlyIfNeeded {
            status.updateDeliveryIfNeeded()
        } else {
            status.updateDelivery()
        }
        recordDeliveryEvents(since: before)
    }

    private func recordDeliveryEvents(since before: DeliverySnapshot) {
        var statusChanges: IDStatusChangedFlag = .allZeros

        // A temp basal that ran its full duration: the two events a cancellation writes, with the other reason.
        if let ended = before.tempBasal, status.tempBasal == nil {
            var eventData = TempBasalAdjustmentEndedHistoryEvent.createEventData(type: .absolute, effectiveDuration: ended.duration ?? 0, endReason: .programmedDurationOver)
            recordAccessControlPoint.createHistoryEvent(for: .tempBasalRateAdjustmentEnded, eventData: eventData)
            if let basalRate = basalProfile.rate(at: Date()) {
                eventData = DeliveredBasalRateChangedHistoryEvent.createEventData(oldRate: ended.rate, newRate: basalRate)
                recordAccessControlPoint.createHistoryEvent(for: .deliveredBasalRateChanged, eventData: eventData)
            }
            statusChanges.formUnion([.activeBasalRateStatusChanged, .historyEventRecordedChanged])
        }

        // A bolus that reached its programmed amount; a cancelled one is recorded by cancelBolus.
        if let delivered = before.bolus, let bolusID = before.activeBolusID, status.bolus == nil {
            var eventData = BolusDeliveredHistoryEvent.createEventDataPart1(id: bolusID, type: .fast, fastAmount: delivered.units, extendedAmount: 0, duration: 0)
            recordAccessControlPoint.createHistoryEvent(for: .bolusDeliveredPart1, eventData: eventData)
            eventData = BolusDeliveredHistoryEvent.createEventDataPart2(timeOffset: 0, endReason: .programmedAmountDelivered)
            recordAccessControlPoint.createHistoryEvent(for: .bolusDeliveredPart2, eventData: eventData)
            statusChanges.formUnion([.activeBolusStatusChanged, .historyEventRecordedChanged])
        }

        // A prime that ran to its amount; Stop Priming records the aborted one itself.
        if let primed = before.priming, status.priming == nil {
            let eventData = PrimingDoneHistoryEvent.createEventData(deliveredAmount: primed.units, terminationReason: .programmedAmountReached)
            recordAccessControlPoint.createHistoryEvent(for: .primingDone, eventData: eventData)
            statusChanges.insert(.historyEventRecordedChanged)
        }

        let warningLevel = Double(status.reservoirLevelWarningThresholdInUnits)
        if before.reservoirRemaining > warningLevel, status.reservoirRemaining <= warningLevel {
            recordReservoirRemainingAmountChanged()
            statusChanges.formUnion([.reservoirStatusChanged, .historyEventRecordedChanged])
        }

        if recordOperationalStateChangeIfNeeded(from: before.operationalState) {
            statusChanges.formUnion([.operationalStateChanged, .historyEventRecordedChanged])
        }

        triggerStatusIndications(for: statusChanges)
    }

    /// Writes an Operational State Changed event when the state differs from `oldState`; returns whether it did.
    @discardableResult
    private func recordOperationalStateChangeIfNeeded(from oldState: PumpOperationalState) -> Bool {
        let newState = operationalState
        guard newState != oldState else { return false }
        let eventData = OperationalStateChangedHistoryEvent.createEventData(from: oldState, to: newState)
        recordAccessControlPoint.createHistoryEvent(for: .operationalStateChanged, eventData: eventData)
        return true
    }

    private func recordReservoirRemainingAmountChanged() {
        let eventData = ReservoirRemainingAmountChangedHistoryEvent.createEventData(remainingAmount: reservoirRemaining)
        recordAccessControlPoint.createHistoryEvent(for: .reservoirRemainingAmountChanged, eventData: eventData)
    }

    func triggerStatusIndications(for statusChanges: IDStatusChangedFlag) {
        guard statusChanges != .allZeros,
              statusChanges != statusChangedCharacteristic.flags
        else { return }
        
        if statusChanges.contains(.therapyControlStateChanged) ||
            statusChanges.contains(.operationalStateChanged) ||
            statusChanges.contains(.reservoirStatusChanged)
        {
            statusCharacteristic.triggerIndication()
        }
        
        if statusChanges.contains(.annunciationStatusChanged) {
            annunciationStatusCharacteristic.triggerAnnunciation(for: status.currentAnnunciation)
        }
        
        statusChangedCharacteristic.triggerIndication(for: statusChanges)
    }
}

// MARK: - E2E Protecdtion Delegate

extension MockInsulinDeliveryPump: E2EProtectionDelegate {
    public var isE2EProtectionSupported: Bool {
        featureCharacteristic.flags.contains(.supportedE2EProtection)
    }
}

// MARK: - Status Characteristic Delegate

extension MockInsulinDeliveryPump: IDStatusCharacteristicDelegate {
    public var therapyState: InsulinTherapyControlState {
        status.therapyState
    }
    
    public var operationalState: PumpOperationalState {
        status.operationalState
    }
    
    public var reservoirRemaining: Double {
        status.reservoirRemaining
    }

    public var pendingReservoirLevelOverride: Double? {
        get { lockedReservoirOverride.value }
        set { lockedReservoirOverride.value = newValue }
    }

    public var reportedReservoirRemaining: Double {
        guard let forced = lockedReservoirOverride.value else { return reservoirRemaining }
        lockedReservoirOverride.value = nil
        ConsoleOut.shared.logMessage(message: "reporting tester reservoir level \(forced) U in Status, once")
        return forced
    }

    /// Indicates a Status carrying `level` at once; a controller that is not subscribed gets it on its next read.
    public func reportReservoirLevelOnce(_ level: Double) {
        pendingReservoirLevelOverride = level
        statusCharacteristic.triggerIndication()   // builds its value only when a controller is subscribed
    }

    // MARK: Power cycle

    /// Everything a host needs to bring this pump back after a power cycle; hand it to `init(gattServer:messageQueue:status:)`
    /// through `MockInsulinDeliveryPumpStatus(rawValue:)` and then call `resumeAfterPowerCycle()`.
    public var persistedState: MockInsulinDeliveryPumpStatus.RawValue { status.rawValue }

    /// Picks up with a restored status. Whatever was being delivered when the pump went off ended at that moment
    /// and is recorded as aborted; the schedule resumes from now without charging the time spent off.
    public func resumeAfterPowerCycle() {
        let now = Date()
        let offSince = min(status.lastAccountingDate, now)

        if let bolusID = status.activeBolusDeliveryStatus.id, status.bolus != nil {
            status.cancelBolus(at: offSince) { [self] result in
                guard case .success(let delivered) = result else { return }
                var eventData = BolusDeliveredHistoryEvent.createEventDataPart1(id: bolusID, type: .fast, fastAmount: delivered.insulinDelivered, extendedAmount: 0, duration: 0)
                recordAccessControlPoint.createHistoryEvent(for: .bolusDeliveredPart1, eventData: eventData)
                eventData = BolusDeliveredHistoryEvent.createEventDataPart2(timeOffset: 0, endReason: .errorAbort)
                recordAccessControlPoint.createHistoryEvent(for: .bolusDeliveredPart2, eventData: eventData)
            }
        }
        if let tempBasal = status.tempBasal {
            let effective = max(0, min(offSince.timeIntervalSince(tempBasal.startTime), tempBasal.duration ?? 0))
            status.cancelTempBasal(at: offSince) { _ in }
            var eventData = TempBasalAdjustmentEndedHistoryEvent.createEventData(type: .absolute, effectiveDuration: effective, endReason: .errorAbort)
            recordAccessControlPoint.createHistoryEvent(for: .tempBasalRateAdjustmentEnded, eventData: eventData)
            if let basalRate = basalProfile.rate(at: now) {
                eventData = DeliveredBasalRateChangedHistoryEvent.createEventData(oldRate: tempBasal.rate, newRate: basalRate)
                recordAccessControlPoint.createHistoryEvent(for: .deliveredBasalRateChanged, eventData: eventData)
            }
        }

        status.resumeAfterPowerCycle(at: now)
        ConsoleOut.shared.logMessage(message: "resumed after a power cycle: off since \(offSince), therapy \(therapyState), \(operationalState)")
        delegate?.mockPumpDidUpdate(self)
    }

    /// Writes a Reservoir Remaining Amount Changed event carrying `level`, dated `age` into the past: a tester's
    /// stale (and possibly out-of-range) value in the history, which the controller fetches like any new record.
    public func recordReservoirLevelEvent(_ level: Double, backdatedBy age: TimeInterval) {
        let eventData = ReservoirRemainingAmountChangedHistoryEvent.createEventData(remainingAmount: level)
        recordAccessControlPoint.createHistoryEvent(for: .reservoirRemainingAmountChanged, eventData: eventData, backdatedBy: age)
        ConsoleOut.shared.logMessage(message: "recorded tester reservoir level \(level) U dated \(age.minutes) min back")
        triggerStatusIndications(for: [.historyEventRecordedChanged])
    }
}

// MARK: - Status Reader Control Point Delegate

extension MockInsulinDeliveryPump: IDStatusReaderControlPointCharacteristicDelegate {
    public func getActiveBolusIDs() -> [BolusID] {
        guard let bolusID = status.activeBolusDeliveryStatus.id else {
            return []
        }
        return [bolusID]
    }
    
    public func isBolusIDActive(_ bolusID: BolusID) -> Bool {
        bolusID == status.activeBolusDeliveryStatus.id
    }
    
    public var activeBolusDeliveryStatus: BolusDeliveryStatus {
        status.activeBolusDeliveryStatus
    }
    
    public func getActiveBolusDelivery(for bolusID: BolusID, bolusValueSelection: BolusValueSelection) -> (bolusType: BolusType, fastAmount: Double, extendedAmount: Double, duration: TimeInterval, delay: TimeInterval?, templateNumber: UInt8?, activationType: IDBolusActivationType?, isMeal: Bool, isCorrection: Bool) {
        runDeliveryAccounting()

        guard status.activeBolusDeliveryStatus != .noActiveBolus else {
            return (bolusType: .undetermined, fastAmount: 0, extendedAmount: 0, duration: 0, delay: nil, templateNumber: nil, activationType: nil, isMeal: false, isCorrection: false)
        }
        
        let duration = Date().timeIntervalSince(status.activeBolusDeliveryStatus.startTime ?? Date().addingTimeInterval(-TimeInterval.seconds(10)))
        let amount: Double
        switch bolusValueSelection {
        case .programmed:
            amount = status.activeBolusDeliveryStatus.insulinProgrammed
        case .delivered:
            amount = min(duration * status.estimatedDeliveryRate, status.activeBolusDeliveryStatus.insulinProgrammed)
        case .remaining:
            let amountDelivered = min(duration * status.estimatedDeliveryRate, status.activeBolusDeliveryStatus.insulinProgrammed)
            amount = max(status.activeBolusDeliveryStatus.insulinProgrammed - amountDelivered, 0)
        }
        return (bolusType: .fast, fastAmount: amount, extendedAmount: 0, duration: 0, delay: nil, templateNumber: nil, activationType: .manualBolus, isMeal: false, isCorrection: false)
    }
    
    public var activeBasalRate: Double? {
        status.activeBasalRate
    }

    public var isTempBasal: Bool {
        status.tempBasal != nil
    }

    /// When the running temp basal ends; a plain read for a display, unlike `getActiveBasalDelivery()`
    /// which also runs the delivery accounting.
    public var tempBasalEndDate: Date? {
        status.tempBasal?.endTime
    }

    /// The tester's response override for delivery commands; the host shows and sets it.
    public var commandResponseOverride: CommandResponseOverride {
        get { commandControlPoint.responseOverride }
        set {
            guard commandControlPoint.responseOverride != newValue else { return }
            commandControlPoint.responseOverride = newValue
            delegate?.mockPumpDidUpdate(self)
        }
    }
    
    public func getActiveBasalDelivery() -> (profileNumber: UInt8, rate: Double, tempBasalType: TempBasalType?, tempBasalRate: Double?, tempBasalDurationProgrammed: TimeInterval?, tempBasalDurationRemaining: TimeInterval?, tempBasalTemplateNumber: UInt8?, basalDeliveryContext: BasalDeliveryContext?) {
        runDeliveryAccounting()
        let basalRate = status.basalProfile?.rate(at: Date())
        
        var tempBasalType: TempBasalType? = nil
        var tempBasalRate: Double? = nil
        var tempBasalDurationProgrammed: TimeInterval? = nil
        var tempBasalDurationRemaining: TimeInterval? = nil
        var basalDeliveryContext: BasalDeliveryContext = .remoteControl
        if let tempBasal = status.tempBasal {
            tempBasalType = .absolute
            basalDeliveryContext = .aidController
            tempBasalRate = tempBasal.rate
            tempBasalDurationProgrammed = tempBasal.duration
            tempBasalDurationRemaining = max(tempBasal.endTime?.timeIntervalSince(Date()) ?? 0, 0)
        }
        return (profileNumber: 1, rate: basalRate ?? 0, tempBasalType: tempBasalType, tempBasalRate: tempBasalRate, tempBasalDurationProgrammed: tempBasalDurationProgrammed, tempBasalDurationRemaining: tempBasalDurationRemaining, tempBasalTemplateNumber: nil, basalDeliveryContext: basalDeliveryContext)
    }
    
    public func getTotalDailyInsulin() -> (bolusDelivered: Double, basalDelivered: Double) {
        runDeliveryAccounting()
        return (bolusDelivered: 15.5, basalDelivered: 8.2)
    }
    
    public func getCounterDuration(for counterType: CounterType, counterValueSelection: CounterValueSelection) -> TimeInterval {
        let remaining: TimeInterval
        let elasped: TimeInterval
        switch counterType {
        case .lifetime:
            remaining = .days(4)
            elasped = .days(6)
        case .loanerTime:
            remaining = .days(60)
            elasped = .days(180)
        case .reservoirInsulinOperationTime:
            remaining = .hours(12)
            elasped = .hours(70)
        case .warrantyTime:
            remaining = .days(10)
            elasped = .days(90)
        }
        
        return counterValueSelection == .elasped ? elasped : remaining
    }
    
    public func getDeliveredInsulin() -> (bolusDelivered: Double, basalDelivered: Double) {
        runDeliveryAccounting()
        return (status.bolusDelivered, status.basalDelivered)
    }

    public func getInsulinOnBoard() -> (amount: Double, duration: TimeInterval?) {
        runDeliveryAccounting()
        return (amount: 2.4, duration: .minutes(60))
    }
}

// MARK: - Command Control Point Delegate
extension MockInsulinDeliveryPump: IDCommandControlPointCharacteristicDelegate {
    
    public var basalProfileTemplateNumber: TemplateNumber {
        1
    }
    
    public var basalProfile: [BasalSegment] {
        status.basalProfile ?? []
    }

    public var basalProfileConfigured: Bool {
        !(basalProfile.isEmpty)
    }
    
    public var basalProfileComplete: Bool {
        basalProfile.isComplete
    }

    public var basalRateProfileActivated: Bool {
        status.basalRateProfileActivated
    }
    
    public var maxBolusAmount: Double {
        status.maxBolusAmount
    }

    public var isBolusActive: Bool {
        status.bolus != nil && !status.bolus!.isFinished(at: Date())
    }

    public func setTherapyControlState(_ state: InsulinTherapyControlState) -> Bool {
        // Running needs a complete, activated profile to deliver from; stopping must always be possible.
        guard operationalState == .ready,
              state == .stop || (basalProfileComplete && basalRateProfileActivated)
        else {
            return false
        }

        let now = Date()
        switch state {
        case .stop:
            // Stop means no insulin at all: an active bolus or temp basal ends now, with its own history events,
            // and the schedule stops accruing until Run.
            if isBolusActive, let bolusID = status.activeBolusDeliveryStatus.id {
                _ = cancelBolus(for: bolusID)
            }
            _ = cancelTempBasal()
            status.suspendInsulinDelivery(at: now)
        case .run:
            status.startInsulinDelivery(at: now)
        default:
            break
        }

        let oldState = status.pumpState.deviceInformation?.therapyControlState ?? .undetermined
        status.pumpState.deviceInformation?.therapyControlState = state
        let eventData = TherapyControlStateChangedHistoryEvent.createEventData(from: oldState, to: state)
        recordAccessControlPoint.createHistoryEvent(for: .therapyControlStateChanged, eventData: eventData)
        triggerStatusIndications(for: [.therapyControlStateChanged, .historyEventRecordedChanged])
        return true
    }
    
    // MARK: Internal failure

    /// The internal failure the tester has set, by the annunciation that announced it; nil while the pump is sound.
    public var deviceFault: AnnunciationType? { currentDeviceFault }

    /// Puts the pump into an internal failure while the link stays up: delivery stops the way Stop Therapy
    /// stops it, with the bolus and temp basal ending in the history; the operational state drops to Standby;
    /// an annunciation of `type` says why. Delivery commands are refused until `clearDeviceFault()`.
    public func failDevice(with type: AnnunciationType = .systemIssue) {
        guard deviceFault == nil else { return }
        if therapyState == .run { _ = setTherapyControlState(.stop) }
        if operationalState == .priming { _ = stopPriming() }
        let stateBefore = operationalState
        operationalStateBeforeFault = stateBefore
        status.pumpState.deviceInformation?.pumpOperationalState = .standby
        recordOperationalStateChangeIfNeeded(from: stateBefore)
        currentDeviceFault = type
        ConsoleOut.shared.logMessage(message: "device fault set: \(type)")
        issueGeneralAnnunciation(annunciationType: type)
        triggerStatusIndications(for: [.operationalStateChanged, .historyEventRecordedChanged])
        delegate?.mockPumpDidUpdate(self)
    }

    /// Ends the failure: the pump goes back to the operational state it had before the fault. Therapy stays
    /// stopped, as after a real recovery; the controller or the tester runs it again.
    public func clearDeviceFault() {
        guard deviceFault != nil else { return }
        currentDeviceFault = nil
        let stateBefore = operationalState
        status.pumpState.deviceInformation?.pumpOperationalState = operationalStateBeforeFault
        recordOperationalStateChangeIfNeeded(from: stateBefore)
        ConsoleOut.shared.logMessage(message: "device fault cleared, pump \(operationalState)")
        triggerStatusIndications(for: [.operationalStateChanged, .historyEventRecordedChanged])
        delegate?.mockPumpDidUpdate(self)
    }

    public func issueGeneralAnnunciation(annunciationType: AnnunciationType, auxiliaryData: Data? = nil) {
        guard let annunciation = annunciationStatusCharacteristic.generateAnnunciation(for: annunciationType, auxiliaryData: auxiliaryData) else { return }
        status.addAnnunciation(annunciation)
        recordAnnunciationStatusChanged(identifier: annunciation.identifier, type: annunciation.type, status: .pending)
        triggerStatusIndications(for: [.annunciationStatusChanged, .historyEventRecordedChanged])
    }
    
    /// The event is two records; part 2 carries only the optional auxiliary fields, none of which the pump uses.
    private func recordAnnunciationStatusChanged(identifier: AnnunciationIdentifier, type: AnnunciationType, status: AnnunciationStatus) {
        var eventData = AnnunciationStatusChangedHistoryEvent.createEventDataPart1(identifier: identifier, type: type, status: status)
        recordAccessControlPoint.createHistoryEvent(for: .annunciationStatusChangedPart1, eventData: eventData)
        eventData = AnnunciationStatusChangedHistoryEvent.createEventDataPart2()
        recordAccessControlPoint.createHistoryEvent(for: .annunciationStatusChangedPart2, eventData: eventData)
    }

    public func issueBolusCancelledAnnunciation(for bolusDeliveryStatus: BolusDeliveryStatus) {
        issueGeneralAnnunciation(annunciationType: .bolusCanceled, auxiliaryData:bolusDeliveryStatus.auxiliaryData)
    }

    public func changeAnnunciationStatus(_ annunciationStatus: AnnunciationStatus, for identifier: AnnunciationIdentifier) -> Bool {
        guard let annunciation = status.annunciation(with: identifier) else { return false }

        recordAnnunciationStatusChanged(identifier: identifier, type: annunciation.type, status: annunciationStatus)
        var statusChanges: IDStatusChangedFlag = [.historyEventRecordedChanged]
        
        if annunciationStatus == .confirmed {
            status.confirmAnnunciation(annunciation)
            statusChanges.insert(.annunciationStatusChanged)
        } else if annunciationStatus == .snoozed {
            status.snoozeAnnunciation(annunciation)
            statusChanges.insert(.annunciationStatusChanged)
        }

        triggerStatusIndications(for: statusChanges)
        return true
    }
    
    public func updateBasalProfile(basalSegment: BasalSegment) {
        // Time blocks are numbered from 1; block 0 would index before the start of the profile.
        guard basalSegment.index >= 1 else { return }
        if status.basalProfile == nil {
            status.basalProfile = []
        }

        if basalSegment.index <= status.basalProfile!.count  {
            status.basalProfile![Int(basalSegment.index-1)] = basalSegment
        } else {
            status.basalProfile!.append(basalSegment)
        }
        let eventData = BasalRateProfileTimeBlockChangedHistoryEvent.createEventData(templateNumber: basalProfileTemplateNumber, timeBlockNumber: basalSegment.index, duration: basalSegment.duration, rate: basalSegment.rate)
        recordAccessControlPoint.createHistoryEvent(for: .basalRateProfileTimeBlockChanged, eventData: eventData)
        var statusChanges: IDStatusChangedFlag = [.activeBasalRateStatusChanged, .historyEventRecordedChanged]
        // A pump primed before its profile was complete has been waiting for this block; it is ready now.
        if operationalState == .waiting, basalProfileComplete, status.totalPrimingInsulin > 0 {
            status.pumpState.deviceInformation?.pumpOperationalState = .ready
            recordOperationalStateChangeIfNeeded(from: .waiting)
            statusChanges.insert(.operationalStateChanged)
        }
        triggerStatusIndications(for: statusChanges)
    }
    
    public func resetBasalProfile() {
        status.basalProfile?.removeAll()
    }
    
    public func setTempBasal(rate: Double, duration: TimeInterval, deliveryContext: BasalDeliveryContext, now: Date, changeTempBasal: Bool) -> Bool {
        guard (status.tempBasal == nil && !changeTempBasal) ||
                (status.tempBasal != nil && changeTempBasal) ||
                (status.tempBasal?.isFinished(at: now) ?? false && !changeTempBasal)
        else { return false }
        
        let tempBasal = status.tempBasal

        status.setTempBasal(unitsPerHour: rate, duration: duration)
        var eventData: Data
        if changeTempBasal, let running = tempBasal, !running.isFinished(at: now) {
            // Changing the running adjustment in place is its own event, not a second start.
            eventData = TempBasalAdjustmentChangedHistoryEvent.createEventData(type: .absolute, rate: rate, durationProgrammed: duration, durationElapsed: now.timeIntervalSince(running.startTime))
            recordAccessControlPoint.createHistoryEvent(for: .tempBasalRateAdjustmentChanged, eventData: eventData)
        } else {
            eventData = TempBasalAdjustmentStartedHistoryEvent.createEventData(type: .absolute, rate: rate, duration: duration)
            recordAccessControlPoint.createHistoryEvent(for: .tempBasalRateAdjustmentStarted, eventData: eventData)
        }

        if let tempBasal {
            eventData = DeliveredBasalRateChangedHistoryEvent.createEventData(oldRate: tempBasal.rate, newRate: rate)
        } else if let basalRate = basalProfile.rate(at: Date()) {
            eventData = DeliveredBasalRateChangedHistoryEvent.createEventData(oldRate: basalRate, newRate: rate)
        }
        recordAccessControlPoint.createHistoryEvent(for: .deliveredBasalRateChanged, eventData: eventData)
        
        triggerStatusIndications(for: [.activeBasalRateStatusChanged, .historyEventRecordedChanged])

        return true
    }
    
    public func cancelTempBasal() -> Bool {
        let now = Date()
        guard let tempBasal = status.tempBasal,
              !tempBasal.isFinished(at: now)
        else { return false }
        
        let duration = now.timeIntervalSince(tempBasal.startTime)
        status.cancelTempBasal(at: now) { _ in }
        var eventData = TempBasalAdjustmentEndedHistoryEvent.createEventData(type: .absolute, effectiveDuration: duration, endReason: .canceled)
        recordAccessControlPoint.createHistoryEvent(for: .tempBasalRateAdjustmentEnded, eventData: eventData)
        
        if let basalRate = basalProfile.rate(at: Date()) {
            eventData = DeliveredBasalRateChangedHistoryEvent.createEventData(oldRate: tempBasal.rate, newRate: basalRate)
            recordAccessControlPoint.createHistoryEvent(for: .deliveredBasalRateChanged, eventData: eventData)
        }
        
        issueGeneralAnnunciation(annunciationType: .tempBasalCanceled)
        
        triggerStatusIndications(for: [.activeBasalRateStatusChanged, .historyEventRecordedChanged])
        
        return true
    }
    
    public func setBolus(_ amount: Double, activationType: IDBolusActivationType) -> BolusID {
        let activeBolusDeliveryStatus = status.setBolus(amount)
        
        var eventData = BolusProgrammedHistoryEvent.createEventDataPart1(id: activeBolusDeliveryStatus.id!, type: .fast, fastAmount: amount, extendedAmount: 0, duration: 0)
        recordAccessControlPoint.createHistoryEvent(for: .bolusProgrammedPart1, eventData: eventData)
        
        eventData = BolusProgrammedHistoryEvent.createEventDataPart2()
        recordAccessControlPoint.createHistoryEvent(for: .bolusProgrammedPart2, eventData: eventData)
        
        triggerStatusIndications(for: [.activeBolusStatusChanged, .historyEventRecordedChanged])
        
        return activeBolusDeliveryStatus.id!
    }
    
    public func cancelBolus(for bolusID: BolusID) -> Bool {
        let now = Date()
        guard status.activeBolusDeliveryStatus.id == bolusID,
              let bolus = status.bolus,
              !bolus.isFinished(at: now)
        else {
            return false
        }
        status.cancelBolus(at: now, completion: { result in
            switch result {
            case .success(let activeBolusDeliveryStatus):
                var eventData = BolusDeliveredHistoryEvent.createEventDataPart1(id: activeBolusDeliveryStatus.id!, type: .fast, fastAmount: activeBolusDeliveryStatus.insulinDelivered, extendedAmount: 0, duration: 0)
                self.recordAccessControlPoint.createHistoryEvent(for: .bolusDeliveredPart1, eventData: eventData)
                eventData = BolusDeliveredHistoryEvent.createEventDataPart2(timeOffset: 0, endReason: .canceled)
                self.recordAccessControlPoint.createHistoryEvent(for: .bolusDeliveredPart2, eventData: eventData)
                self.issueBolusCancelledAnnunciation(for: activeBolusDeliveryStatus)
                self.triggerStatusIndications(for: [.activeBolusStatusChanged, .historyEventRecordedChanged])
            default:
                break
            }
        })
        return true
    }
    
    public func activateBasalRateProfile() {
        guard status.basalRateProfileActivated == false else { return }
        let eventData = ProfileTemplateActivatedHistoryEvent.createEventData(type: .basalRate, oldTemplateNumber: 0, newTemplateNumber: basalProfileTemplateNumber)
        recordAccessControlPoint.createHistoryEvent(for: .profileTemplateActivated, eventData: eventData)
        status.basalRateProfileActivated = true
        triggerStatusIndications(for: [.activeBasalRateStatusChanged, .historyEventRecordedChanged])
    }
    
    public func startPriming(_ amount: Double) -> Bool {
        guard status.therapyState != .run, deviceFault == nil else { return false }

        let stateBefore = operationalState
        status.startPriming(amount)
        let eventData = PrimingStartedHistoryEvent.createEventData(amount: amount)
        recordAccessControlPoint.createHistoryEvent(for: .primingStarted, eventData: eventData)
        recordOperationalStateChangeIfNeeded(from: stateBefore)
        triggerStatusIndications(for: [.operationalStateChanged, .historyEventRecordedChanged])
        return true
    }

    public func stopPriming() -> Bool {
        let stateBefore = operationalState
        guard status.priming != nil,
              let deliveredAmount = status.stopPriming()
        else { return false }

        let eventData = PrimingDoneHistoryEvent.createEventData(deliveredAmount: deliveredAmount, terminationReason: .abortedByUser)
        recordAccessControlPoint.createHistoryEvent(for: .primingDone, eventData: eventData)
        recordOperationalStateChangeIfNeeded(from: stateBefore)
        triggerStatusIndications(for: [.operationalStateChanged, .historyEventRecordedChanged])
        return true
    }

    public func setMaxBolusAmount(_ amount: Double) {
        let oldAmount = maxBolusAmount
        status.maxBolusAmount = amount
        let eventData = MaxBolusAmountChangedHistoryEvent.createEventData(oldAmount: oldAmount, newAmount: amount)
        recordAccessControlPoint.createHistoryEvent(for: .maxBolusAmountChanged, eventData: eventData)
        triggerStatusIndications(for: [.historyEventRecordedChanged])
    }

    public func updateInitialReservoirFillLevel(_ fillLevel: Double) {
        status.pumpState.deviceInformation?.reservoirLevel = fillLevel
        status.initialReservoirLevel = fillLevel
        recordReservoirRemainingAmountChanged()
        triggerStatusIndications(for: [.reservoirStatusChanged, .historyEventRecordedChanged])
    }

    // MARK: Device time

    /// A controller setting the pump's time is recorded as a Reference Time event so the history can be
    /// re-timed from that point; the Device Time service itself answers the request.
    func respondToDeviceTimeControlPoint(_ request: Data) -> Data? {
        recordTimeUpdateIfProposed(request)
        return deviceTimeControlPoint.responseForRequest(request)
    }

    private func recordTimeUpdateIfProposed(_ request: Data) {
        // Layout as the client builds it: [CRC when E2E] opcode, flags (2), base time (4), time zone, DST, source, accuracy.
        var index = request.startIndex.advanced(by: isE2EProtectionSupported ? 2 : 0)
        guard request.count >= index - request.startIndex + 11,
              DTControlPointOpcode(rawValue: request[index]) == .proposeTimeUpdate
        else { return }
        index += 1
        let flags = TimeUpdateFlags(rawValue: request[index...].to(UInt16.self))
        index += 2
        let baseTime = TimeInterval(request[index...].to(UInt32.self))
        index += 4
        let timeZoneOffset = Int(request[index...].to(Int8.self))
        index += 1
        let dstOffset = request[index]

        let epoch: Date = flags.contains(.epochYear2000) ? .epoch2000 : .epoch1900
        let date = epoch.addingTimeInterval(baseTime)
        let timeZone = TimeZone(secondsFromGMT: timeZoneOffset * 15 * 60) ?? .utc
        recordAccessControlPoint.recordTimeChange(to: date, timeZone: timeZone, dstOffset: dstOffset)
        triggerStatusIndications(for: [.historyEventRecordedChanged])
    }
}

// MARK: - Authorization Control Point Delegate
extension MockInsulinDeliveryPump: ACControlPointDelegate {
    public var currentKeyID: KeyID? {
        guard isSecurityEstablished else { return nil }
        return ecdhKeyID
    }
    
    public func getAuthorizationFeatures() -> Data {
        let qualityOfProtection : QualityOfProtection = [.confidentiality, .integrity, .authentication]
        var flags : FeaturesFlag = [.descriptorsSupported, .resourceHandleToUUIDMapSupported, .initiatePairingSupported, .keyExchangeECDHSupported, .keyExchangeKDFSupported, .invalidateEstablishedSecuritySupported, .protectedResourceWriteSupported, .protectedResourceReadSupported, .protectedResourceNotificationSupported, .protectedResourceIndicationSupported , .keyFormatServerUncompressedPlainSupported, .keyFormatClientUncompressedPlainSupported]
        let oobKeyExchangeCapabilities : OOBCapability = [.string, .onPaper]
        let confirmationStaticOOBNumberCapabilities : OOBCapability = [.string, .onPaper]
        let confirmationInputNumberMaxValue : UInt32 = 0
        let confirmationInputCapabilities : ConfirmationInputCapability = []
        let confirmationOutputNumberMaxValue : UInt32 = 1000
        let confirmationOutputCapabilities : ConfirmationOutputCapability = [.outputNumeric]
                
        var features = Data(flags.rawValue)
        features.append(qualityOfProtection.rawValue)
        features.append(oobKeyExchangeCapabilities.rawValue)
        features.append(confirmationStaticOOBNumberCapabilities.rawValue)
        features.append(confirmationInputNumberMaxValue)
        features.append(confirmationInputCapabilities.rawValue)
        features.append(confirmationOutputNumberMaxValue)
        features.append(confirmationOutputCapabilities.rawValue)

        return features
    }
    
    public func getRestrictionMap(for restrictionMapID: RestrictionMapID, handleFilter: ResourceHandle) -> Data {
        let dataSizeZero: UInt8 = 0
        
        var restrictionMapRecordRestrictionMapID = Data(RecordTypeRestrictionMap.restrictionMapID.rawValue)
        restrictionMapRecordRestrictionMapID.append(restrictionMapID)
        restrictionMapRecordRestrictionMapID.append(dataSizeZero)
                
        let defaultSecurityConfiguration: SecurityConfigurationID = 1
        var restrictionMapRecordDefaultSecurityConfiguration = Data(RecordTypeRestrictionMap.defaultInformationSecurityConfiguration.rawValue)
        restrictionMapRecordDefaultSecurityConfiguration.append(defaultSecurityConfiguration)
        restrictionMapRecordRestrictionMapID.append(dataSizeZero)
        
        var restrictionMap = restrictionMapRecordRestrictionMapID
        restrictionMap.append(contentsOf: restrictionMapRecordDefaultSecurityConfiguration)
        
        return restrictionMap
    }
    
    public func getRestrictionMapIDList() -> Data {
        var restrictionMapIDList = Data(restrictionMapID)
        restrictionMapIDList.append(securityConfigurationID)
        return restrictionMapIDList
    }
    
    public func resourceHandleToUUIDMap() -> [[CBUUID: ResourceHandle]] {
        return [
            [InsulinDeliveryCharacteristicUUID.service.cbUUID: 1,
             InsulinDeliveryCharacteristicUUID.features.cbUUID: 2,
             InsulinDeliveryCharacteristicUUID.status.cbUUID: 3,
             InsulinDeliveryCharacteristicUUID.statusChanged.cbUUID: 4,
             InsulinDeliveryCharacteristicUUID.annunciationStatus.cbUUID: 5,
             InsulinDeliveryCharacteristicUUID.statusReaderControlPoint.cbUUID: 6,
             InsulinDeliveryCharacteristicUUID.commandControlPoint.cbUUID: 7,
             InsulinDeliveryCharacteristicUUID.commandData.cbUUID: 8,
             InsulinDeliveryCharacteristicUUID.recordAccessControlPoint.cbUUID: 9,
             InsulinDeliveryCharacteristicUUID.historyData.cbUUID: 10],
            [DeviceTimeCharacteristicUUID.service.cbUUID: 11,
             DeviceTimeCharacteristicUUID.controlPoint.cbUUID: 12]
        ]
    }
    
    public func uuidForResourceHandle(_ resourceHandle: ResourceHandle) -> CBUUID? {
        let map = resourceHandleToUUIDMap()
        for entry in map {
            for (uuid, mapResourceHandle) in entry {
                if mapResourceHandle == resourceHandle {
                    return uuid
                }
            }
        }
        return nil
    }
    
    public func getInformationSecurityConfiguration(filter: SecurityConfigurationID) -> Data {
        let config1DataSize: UInt8 = 6
        let config1NumControls: UInt8 = 3

        var securityConfiguration = Data(RecordTypeSecurityConfiguration.informationSecurityConfigurationID.rawValue)
        securityConfiguration.append(securityConfigurationID)
        securityConfiguration.append(config1DataSize)
        securityConfiguration.append(config1NumControls)
        securityConfiguration.append(SecurityControlType.nonce.rawValue)
        securityConfiguration.append(SecurityControlType.mac.rawValue)
        securityConfiguration.append(SecurityControlType.authenticatedEncryptedATTPacket.rawValue)
        securityConfiguration.append(ecdhKeyID)
        
        return securityConfiguration
    }
    
    public func getKeyDescriptor(filter: KeyID) -> Data {
        // ECDH Record
        let ecdhKeyID: KeyID = 1
        let ecdhKeyRecordDataSize: UInt8 = 4
        
        var keyDescriptor = Data(KeyType.ecdh.rawValue)
        keyDescriptor.append(ecdhKeyID)
        keyDescriptor.append(ecdhKeyRecordDataSize)
        keyDescriptor.append(KeyFormat.plain.rawValue)
        keyDescriptor.append(KeyFormat.plain.rawValue)
        keyDescriptor.append(EllipticCurve.p256.rawValue)
        keyDescriptor.append(KeyDerivationFunction.hkdfSHA256.rawValue)
        
        // GCM Record
        let ivFixedField = Data(bigEndian: UInt32(0xcafeaffe))
        securityManager.configuration.generatedIVFixedField = ivFixedField
        let ivFixedFieldLittleEndian = Data(ivFixedField.reversed())
        let gcMKeyID: KeyID = 2
        let gcmRecordDataSize: UInt8 = 11
        let gcmRecordMACSize: UInt8 = 8
        let gcmRecordNonceSizeVariable: UInt8 = 8
        let gcmRecordNonceSizeFixed: UInt8 = UInt8(ivFixedField.count)
        let gcmRecordIVFixedField: UInt32 = ivFixedFieldLittleEndian[ivFixedFieldLittleEndian.startIndex...].to(UInt32.self)

        keyDescriptor.append(KeyType.aesGCM.rawValue)
        keyDescriptor.append(gcMKeyID)
        keyDescriptor.append(gcmRecordDataSize)
        keyDescriptor.append(ecdhKeyID)
        keyDescriptor.append(MessageType.protectedResourceValue.rawValue)
        keyDescriptor.append(gcmRecordMACSize)
        keyDescriptor.append(NonceType.sequenceNumberDifferentFixedParts.rawValue)
        keyDescriptor.append(gcmRecordNonceSizeVariable)
        keyDescriptor.append(gcmRecordNonceSizeFixed)
        keyDescriptor.append(gcmRecordIVFixedField)
        
        return keyDescriptor
    }
    
    public func invalidateKey() {
        // Drops the key and resets the nonce sequence, matching the client's deleteStoredKey() and the mock sensor.
        // removeAll() left an empty key behind, which still counted as established.
        // The flag goes first: clearing the key notifies the delegate, which must not see a stale "established".
        isSecurityEstablished = false
        securityManager.prepareForDeactivation()
        delegate?.mockPumpDidUpdate(self)
    }

    public func sendSecureIndication(_ message: Data, to resourceHandle: ResourceHandle) {
        authorizationDataCharacteristic.sendSecureIndication(message, to: resourceHandle)
    }
    
    public func sendSecureNotification(_ message: Data, to resourceHandle: ResourceHandle) {
        authorizationDataCharacteristic.sendSecureNotification(message, to: resourceHandle)
    }
}

// MARK: - Authorization Control Point Delegate
extension MockInsulinDeliveryPump: ACDataCharacteristicDelegate {
    public func processRequest(_ request: Data, for resourceHandle: BluetoothCommonKit.ResourceHandle) -> CBATTError.Code {
        let uuid = uuidForResourceHandle(resourceHandle)
        let response: Data?
        switch uuid {
        case InsulinDeliveryCharacteristicUUID.features.cbUUID:
            response = featureCharacteristic.createData()
        case InsulinDeliveryCharacteristicUUID.status.cbUUID:
            response = statusCharacteristic.createData()
        case InsulinDeliveryCharacteristicUUID.statusChanged.cbUUID:
            response = statusChangedCharacteristic.createData()
        case InsulinDeliveryCharacteristicUUID.annunciationStatus.cbUUID:
            response = annunciationStatusCharacteristic.createDataForCurrentAnnunciation()
        case InsulinDeliveryCharacteristicUUID.statusReaderControlPoint.cbUUID:
            response = statusReaderControlPoint.responseForRequest(request)
        case InsulinDeliveryCharacteristicUUID.commandControlPoint.cbUUID:
            response = commandControlPoint.responseHonouringOverride(for: request)
        case InsulinDeliveryCharacteristicUUID.recordAccessControlPoint.cbUUID:
            response = recordAccessControlPoint.responseForRequest(request)
        case DeviceTimeCharacteristicUUID.controlPoint.cbUUID:
            response = respondToDeviceTimeControlPoint(request)
        case DeviceTimeCharacteristicUUID.feature.cbUUID:
            response = deviceTimeFeatureCharacteristic.createData()
        default:
            ConsoleOut.shared.logMessage(message: "\(#function): Unsupported resource handle \(resourceHandle) (\(String(describing: uuid)))")
            return .attributeNotFound
        }

        guard let response else {
            ConsoleOut.shared.logMessage(message: "\(#function): No response to send to secure request")
            return .success
        }

        let result = authorizationDataCharacteristic.prepareSecureMessageSegments(response, resourceHandle: resourceHandle)
        switch result {
        case .success(let segmentedSecureResponse):
            sendSegmentedSecureResponse(segmentedSecureResponse)
            return .success
        case .failure(let error):
            ConsoleOut.shared.logMessage(message: "\(#function): Failed to prepare secure message segments: \(error)")
            return .unlikelyError
        }
    }
    
    func sendSegmentedSecureResponse(_ segmentedSecureResponse: [Data], indicate: Bool = true) {
        let uuid: CBUUID?
        if indicate,
           gattServer.isCharacteristicSubscribed(ACCharacteristicUUID.dataOutIndicate.cbUUID) == true
        {
            uuid = ACCharacteristicUUID.dataOutIndicate.cbUUID
        } else if !indicate,
                  gattServer.isCharacteristicSubscribed(ACCharacteristicUUID.dataOutNotify.cbUUID) == true
        {
            uuid = ACCharacteristicUUID.dataOutNotify.cbUUID
        } else {
            uuid = nil
            ConsoleOut.shared.logMessage(message: "\(#function): AC data out is not configured for indications or notifications")
        }
        
        guard let uuid else { return }
        
        for secureResponse in segmentedSecureResponse {
            let valuepair = UUIDValuePair(
                uuid: uuid,
                value: secureResponse
            )
            ConsoleOut.shared.logMessage(message: "\(#function): \(valuepair.description) (uuid: \(uuid))")
            messageQueue.addQueueItem(valuepair)
        }
    }
}

// MARK: - Security Manager Delegate
extension MockInsulinDeliveryPump: SecurityManagerDelegate {
    public func securityManagerDidEstablishedSecurity(_ securityManager: BluetoothCommonKit.SecurityManager) {
        isSecurityEstablished = true
        delegate?.mockPumpDidUpdate(self)
    }

    /// Fires on every nonce sequence step as well as on key exchange changes; a host persisting the pairing
    /// saves the configuration here so a relaunch never reuses a nonce.
    public func securityManagerDidUpdateConfiguration(_ securityManager: BluetoothCommonKit.SecurityManager) {
        delegate?.mockPumpDidUpdate(self)
    }
}
