//
//  BolusCanceledAnnunciation.swift
//  InsulinDeliveryServiceKit
//
//  Created by Nathaniel Hamming on 2025-03-14.
//  Copyright © 2025 Tidepool Project. All rights reserved.
//

import HealthKit
import BluetoothCommonKit

public struct BolusCanceledAnnunciation: Annunciation {
    public static let type: AnnunciationType = .bolusCanceled
    public let type: AnnunciationType = type

    public let identifier: AnnunciationIdentifier
    
    public var status: AnnunciationStatus
    
    public var auxiliaryData: Data?

    public let bolusDeliveryStatus: BolusDeliveryStatus

    public var annunciationMessageCauseArgs: [CVarArg] {
        let quantityFormatter = NumberFormatter()
        quantityFormatter.numberStyle = .decimal
        quantityFormatter.minimumFractionDigits = 0
        quantityFormatter.maximumFractionDigits = 3
        let partialAmountString = quantityFormatter.string(from: NSNumber(value: bolusDeliveryStatus.insulinDelivered)) ?? "?"
        let programmedAmountString = quantityFormatter.string(from: NSNumber(value: bolusDeliveryStatus.insulinProgrammed)) ?? "?"
        return [partialAmountString, programmedAmountString]
    }
    
    /// nil when the auxiliary data does not hold a complete canceled-bolus status.
    public init?(identifier: AnnunciationIdentifier,
                 auxiliaryData: Data,
                 status: AnnunciationStatus = .pending)
    {
        guard let bolusDeliveryStatus = BolusDeliveryStatus.canceledBolusStatus(from: auxiliaryData) else { return nil }
        self.identifier = identifier
        self.status = status
        self.bolusDeliveryStatus = bolusDeliveryStatus
        self.auxiliaryData = auxiliaryData
    }

    public init(identifier: AnnunciationIdentifier, bolusDeliveryStatus: BolusDeliveryStatus, status: AnnunciationStatus = .pending) {
        self.identifier = identifier
        self.bolusDeliveryStatus = bolusDeliveryStatus
        self.status = status
        self.auxiliaryData = bolusDeliveryStatus.auxiliaryData
    }
}

extension BolusDeliveryStatus {
    var auxiliaryData: Data? {
        guard let bolusID = id
        else { return nil }
        
        let padding: UInt8 = 0
        
        var auxiliaryData = Data(bolusID)
        auxiliaryData.append(type.rawValue)
        auxiliaryData.append(padding)
        auxiliaryData.append(insulinProgrammed.sfloat)
        auxiliaryData.append(insulinDelivered.sfloat)
        
        return auxiliaryData
    }
    
    /// Bolus ID, type + padding, programmed and delivered amounts.
    static let canceledAuxiliaryDataLength = 8

    /// nil when the auxiliary data is shorter than the fields it must carry.
    static func canceledBolusStatus(from auxiliaryData: Data) -> BolusDeliveryStatus? {
        guard auxiliaryData.count >= canceledAuxiliaryDataLength else { return nil }

        var index = 0
        let bolusID = auxiliaryData[auxiliaryData.startIndex.advanced(by: index)...].to(BolusID.self)
        index += 2
        
        let bolusType = BolusType(rawValue: auxiliaryData[auxiliaryData.startIndex.advanced(by: index)...].to(UInt8.self)) ?? .undetermined
        index += 2
        
        let insulinProgrammed = Data(auxiliaryData[auxiliaryData.startIndex.advanced(by: index)...].to(SFLOAT.self)).sfloatToDouble()
        index += 2
        
        let insulinDelivered = Data(auxiliaryData[auxiliaryData.startIndex.advanced(by: index)...].to(SFLOAT.self)).sfloatToDouble()

        return BolusDeliveryStatus(id: bolusID,
                                     progressState: .canceled,
                                     type: bolusType,
                                     insulinProgrammed: insulinProgrammed,
                                     insulinDelivered: insulinDelivered)
    }
}
