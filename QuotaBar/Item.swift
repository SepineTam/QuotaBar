//
//  Item.swift
//  QuotaBar
//
//  Created by SepineTam on 2026/12/1.
//

import Foundation
import SwiftData

@Model
final class Item {
    var timestamp: Date
    
    init(timestamp: Date) {
        self.timestamp = timestamp
    }
}
