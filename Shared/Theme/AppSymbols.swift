//
//  AppSymbols.swift
//  Shared
//
//  Centralized SF Symbol names used throughout both apps.
//  Use these instead of hardcoded strings for consistency and refactoring safety.
//
//  Created by vlad on 2025-12-04.
//

import SwiftUI

/// Centralized SF Symbol definitions for the Live Team Activities apps
enum AppSymbols {

    // MARK: - Status Icons

    static let running = "play.circle.fill"
    static let completed = "checkmark.circle.fill"
    static let canceled = "xmark.circle.fill"
    static let managerPending = "person.badge.clock"
    static let teamMemberPending = "clock.badge.questionmark"

    // MARK: - Outcome Icons

    static let outcome = "timer"
    static let outcomeAhead = "hare.fill"
    static let outcomeJIT = "clock.fill"
    static let outcomeOverrun = "tortoise.fill"

    // MARK: - Action Icons

    static let pause = "pause"
    static let play = "play.fill"
    static let checkmark = "checkmark"
    static let checkmarkSeal = "checkmark.seal.fill"
    static let xmark = "xmark"
    static let xmarkCircleFill = "xmark.circle.fill"
    static let plus = "plus"
    static let plusCircleFill = "plus.circle.fill"
    static let paperplaneCircleFill = "paperplane.circle.fill"

    // MARK: - Navigation Icons

    static let arrowRight = "arrow.right.circle.dotted"
    static let arrowLeft = "arrow.left.circle.dotted"
    static let arrowDown = "arrow.down.circle.dotted"
    static let arrowTurn = "arrow.turn.down.right"
    static let arrowUturnBackward = "arrow.uturn.backward.circle.fill"
    static let chevronDown = "chevron.down"
    static let chevronRight = "chevron.right"

    // MARK: - Time & Calendar Icons

    static let clock = "clock"
    static let calendar = "calendar"
    static let calendarBadgeClock = "calendar.badge.clock"
    static let timer = "timer"

    // MARK: - Warning & Info Icons

    static let exclamationTriangle = "exclamationmark.triangle.fill"
    static let syncSaving = "arrow.triangle.2.circlepath"
    static let syncFailed = "exclamationmark.icloud.fill"
    static let updateRequired = "arrow.down.app.fill"
    static let infoCircle = "info.circle"
    static let bellBadge = "bell.badge.fill"

    // MARK: - People & Team Icons

    static let myActivities = "person.fill.checkmark"
    static let myTeam = "person.2.crop.square.stack"
    static let teamMembers = "rectangle.3.group.bubble"
    static let allActivities = "person.crop.square.on.square.angled.fill"

    // MARK: - UI Icons

    static let filter = "line.3.horizontal.decrease.circle"
    static let flagFill = "flag.fill"
    static let flagSlash = "flag.slash"
    static let flag = "flag"
    static let flagBadge = "flag.badge.ellipsis"
    static let tray = "tray"
    static let listBulletClipboard = "list.bullet.clipboard"
    static let trayFullFill = "tray.full.fill"

    // MARK: - Tab Navigation Icons

    static let tabAllActivities = "list.bullet.rectangle"
    static let tabRunning = "play.fill"
    static let tabPending = "clock.fill"
    static let tabCompleted = "checkmark.circle.fill"
    static let tabRequests = "checkmark.rectangle.stack"
    static let tabAnalytics = "chart.bar.xaxis"
    static let tabPerson = "person"
    static let tabLog = "server.rack"
    static let tabProjections = "robotic.vacuum"
    static let tabTimeline = "chart.line.flattrend.xyaxis"
    static let booksVertical = "books.vertical"
}

// MARK: - Image Extension

extension Image {
    /// Create an image from an AppSymbols constant
    init(symbol: String) {
        self.init(systemName: symbol)
    }
}
