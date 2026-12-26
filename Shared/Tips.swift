//
//  Tips.swift
//  valta
//
//  Created by vlad on 11/12/2025.
//

import TipKit

struct AvatarTip: Tip {
    var title: Text {
        Text("Team Member")
    }
    var message: Text? {
        Text("Make sure you selected the correct user, it can not be changed")
    }
    var asset: Image? {
        Image(systemName: AppSymbols.allActivities)
    }
}

struct ActivityRowTip: Tip {
    var title: Text {
        Text("Activity Details")
    }
    var message: Text? {
        Text("Click any row for full description and timeline • Right-click for quick actions")
    }
    var asset: Image? {
        Image(systemName: AppSymbols.infoCircle)
    }
}
