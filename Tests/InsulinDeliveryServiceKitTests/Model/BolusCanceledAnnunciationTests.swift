//
//  BolusCanceledAnnunciationTests.swift
//  InsulinDeliveryServiceKit
//
//  Created by Nathaniel Hamming on 2025-03-19.
//  Copyright © 2025 Tidepool Project. All rights reserved.
//

import XCTest
@testable import InsulinDeliveryServiceKit

class BolusCanceledAnnunciationTests: XCTestCase {

    func testInitialization() {
        let type: AnnunciationType = .bolusCanceled
        let identifier: AnnunciationIdentifier = 456

        let bolusID: BolusID = 123
        let bolusType: BolusType = .fast
        let padding: UInt8 = 0x00
        let insulinProgrammed = 2.5
        let insulinDelivered = 1.7
        var auxiliaryData = Data(bolusID)
        auxiliaryData.append(bolusType.rawValue)
        auxiliaryData.append(padding)
        auxiliaryData.append(insulinProgrammed.sfloat)
        auxiliaryData.append(insulinDelivered.sfloat)
    
        let bolusCanceledAnnunciation = BolusCanceledAnnunciation(identifier: identifier,
                                                                  auxiliaryData: auxiliaryData)

        XCTAssertEqual(bolusCanceledAnnunciation?.type, type)
        XCTAssertEqual(bolusCanceledAnnunciation?.identifier, identifier)
        XCTAssertEqual(bolusCanceledAnnunciation?.bolusDeliveryStatus.id, bolusID)
        XCTAssertEqual(bolusCanceledAnnunciation?.bolusDeliveryStatus.type, bolusType)
        XCTAssertEqual(bolusCanceledAnnunciation?.bolusDeliveryStatus.insulinProgrammed, insulinProgrammed)
        XCTAssertEqual(bolusCanceledAnnunciation?.bolusDeliveryStatus.insulinDelivered, insulinDelivered)
    }

    func testInitializationWithShortAuxiliaryDataFails() {
        let bolusID: BolusID = 123
        var auxiliaryData = Data(bolusID)
        auxiliaryData.append(BolusType.fast.rawValue)
        auxiliaryData.append(UInt8(0x00))
        auxiliaryData.append(2.5.sfloat)
        XCTAssertEqual(auxiliaryData.count, 6)

        XCTAssertNil(BolusCanceledAnnunciation(identifier: 456, auxiliaryData: Data()))
        XCTAssertNil(BolusCanceledAnnunciation(identifier: 456, auxiliaryData: Data(bolusID)))
        XCTAssertNil(BolusCanceledAnnunciation(identifier: 456, auxiliaryData: auxiliaryData))
        XCTAssertNil(BolusDeliveryStatus.canceledBolusStatus(auxiliaryData: auxiliaryData))

        auxiliaryData.append(1.7.sfloat)
        XCTAssertNotNil(BolusCanceledAnnunciation(identifier: 456, auxiliaryData: auxiliaryData))
        XCTAssertEqual(BolusDeliveryStatus.canceledBolusStatus(auxiliaryData: auxiliaryData)?.id, bolusID)
    }

    func testInitializationIgnoresTrailingAuxiliaryData() {
        let bolusID: BolusID = 123
        var auxiliaryData = Data(bolusID)
        auxiliaryData.append(BolusType.fast.rawValue)
        auxiliaryData.append(UInt8(0x00))
        auxiliaryData.append(2.5.sfloat)
        auxiliaryData.append(1.7.sfloat)
        auxiliaryData.append(UInt16(0xBEEF))

        let bolusCanceledAnnunciation = BolusCanceledAnnunciation(identifier: 456, auxiliaryData: auxiliaryData)
        XCTAssertEqual(bolusCanceledAnnunciation?.bolusDeliveryStatus.id, bolusID)
        XCTAssertEqual(bolusCanceledAnnunciation?.bolusDeliveryStatus.insulinDelivered, 1.7)
    }
}
