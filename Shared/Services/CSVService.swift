//
//  CSVService.swift
//  Shared
//
//  Handles CSV parsing and serialization for Activities and Teams.
//
//  Created by vlad on 2025-12-04.
//

import Foundation
import SwiftUI

/// Represents a parsed team member entry from CSV
struct TeamMemberEntry {
    let teamName: String
    let member: TeamMember
    let managerEmail: String?
}

/// Result of parsing activities.csv.
///
/// `passthroughRows` holds every data row this client could not turn into an `Activity`
/// (unknown member, unparseable dates, invalid id, too few columns…). They are written back
/// verbatim on save so a client never deletes data it does not understand — e.g. rows for a
/// member missing from this client's copy of teams.csv, or rows written by a newer app version.
struct ParsedActivities {
    var activities: [Activity]
    var passthroughRows: [[String]]
}

// MARK: - CSV Parsing Protocol

/// Protocol for CSV parsing and serialization operations
protocol CSVParsing {
    func parseActivities(csvString: String, teamMembers: [TeamMember]) -> [Activity]
    func serializeActivities(_ activities: [Activity]) -> String
    func parseTeams(csvString: String) -> [TeamMemberEntry]

    /// Parses activities and keeps unparseable rows for lossless round-tripping.
    func parseActivitiesPreservingRows(csvString: String, teamMembers: [TeamMember]) -> ParsedActivities
    /// Serializes activities followed by passthrough rows (written back unchanged).
    func serializeActivities(_ activities: [Activity], passthroughRows: [[String]]) -> String
}

// MARK: - CSV Service

class CSVService: CSVParsing {
    static let shared = CSVService()

    static let activitiesHeader = "id,name,description,memberName,priority,status,outcome,createdAt,deadline,startedAt,completedAt,manager"

    private let dateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private let fractionalDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// Legacy/seed format seen in existing data: "2026-01-17 08:46:13 +0000".
    private let legacyDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter
    }()

    private func parseDate(_ string: String) -> Date? {
        guard !string.isEmpty else { return nil }
        return dateFormatter.date(from: string)
            ?? fractionalDateFormatter.date(from: string)
            ?? legacyDateFormatter.date(from: string)
    }

    // MARK: - Activities

    func parseActivities(csvString: String, teamMembers: [TeamMember]) -> [Activity] {
        parseActivitiesPreservingRows(csvString: csvString, teamMembers: teamMembers).activities
    }

    func parseActivitiesPreservingRows(csvString: String, teamMembers: [TeamMember]) -> ParsedActivities {
        var activities: [Activity] = []
        var passthrough: [[String]] = []
        var seenIds = Set<UUID>()

        let records = parseCSVRecords(csvString)

        // Skip header row
        guard records.count > 1 else { return ParsedActivities(activities: [], passthroughRows: []) }

        for columns in records.dropFirst() {
            // Skip blank lines entirely (nothing to preserve)
            if columns.allSatisfy({ $0.isEmpty }) { continue }

            guard let activity = parseActivityRow(columns, teamMembers: teamMembers),
                  !seenIds.contains(activity.id) else {
                passthrough.append(columns)
                continue
            }

            seenIds.insert(activity.id)
            activities.append(activity)
        }

        return ParsedActivities(activities: activities, passthroughRows: passthrough)
    }

    /// Schema: id,name,description,memberName,priority,status,outcome,createdAt,deadline,startedAt,completedAt,manager
    private func parseActivityRow(_ columns: [String], teamMembers: [TeamMember]) -> Activity? {
        guard columns.count >= 9 else { return nil }

        guard let id = UUID(uuidString: columns[0]) else {
            print("Warning: Invalid activity id '\(columns[0])' — row preserved as-is")
            return nil
        }

        let name = columns[1]
        let description = columns[2]
        let memberName = columns[3]
        let priorityString = columns[4]
        let statusString = columns[5]
        let outcomeString = columns[6]
        let createdAtString = columns[7]
        let deadlineString = columns[8]
        let startedAtString = columns.count > 9 ? columns[9] : ""
        let completedAtString = columns.count > 10 ? columns[10] : ""
        let managerEmail = columns.count > 11 ? columns[11].trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let finalManagerEmail = (managerEmail?.isEmpty ?? true) ? nil : managerEmail

        // Find assigned member
        guard let member = teamMembers.findMember(byName: memberName) else {
            print("Warning: Member \(memberName) not found for activity \(name) — row preserved as-is")
            return nil
        }

        // Unknown status would be silently rewritten on save; preserve instead.
        guard let status = ActivityStatus(rawValue: statusString) else {
            print("Warning: Unknown status '\(statusString)' for activity \(name) — row preserved as-is")
            return nil
        }

        // Parse Dates
        guard let createdAt = parseDate(createdAtString),
              let deadline = parseDate(deadlineString) else {
            print("Warning: Unparseable dates for activity \(name) — row preserved as-is")
            return nil
        }

        return Activity(
            id: id,
            name: name,
            description: description,
            assignedMember: member,
            priority: parsePriority(priorityString),
            status: status,
            outcome: ActivityOutcome(rawValue: outcomeString),
            createdAt: createdAt,
            deadline: deadline,
            startedAt: parseDate(startedAtString),
            completedAt: parseDate(completedAtString),
            managerEmail: finalManagerEmail
        )
    }

    func serializeActivities(_ activities: [Activity]) -> String {
        serializeActivities(activities, passthroughRows: [])
    }

    func serializeActivities(_ activities: [Activity], passthroughRows: [[String]]) -> String {
        var csv = Self.activitiesHeader + "\n"

        for activity in activities {
            let row = [
                escapeCSV(activity.id.uuidString),
                escapeCSV(activity.name),
                escapeCSV(activity.description),
                escapeCSV(activity.assignedMember.name),
                escapeCSV(activity.priority.shortName.lowercased()), // p0, p1 etc
                escapeCSV(activity.status.rawValue),
                escapeCSV(activity.outcome?.rawValue ?? ""),
                escapeCSV(dateFormatter.string(from: activity.createdAt)),
                escapeCSV(dateFormatter.string(from: activity.deadline)),
                escapeCSV(activity.startedAt.map { dateFormatter.string(from: $0) } ?? ""),
                escapeCSV(activity.completedAt.map { dateFormatter.string(from: $0) } ?? ""),
                escapeCSV(activity.managerEmail ?? "")
            ]

            csv += row.joined(separator: ",") + "\n"
        }

        for row in passthroughRows {
            csv += row.map { escapeCSV($0, normalizeQuotes: false) }.joined(separator: ",") + "\n"
        }

        return csv
    }

    // MARK: - Teams

    func parseTeams(csvString: String) -> [TeamMemberEntry] {
        var members: [TeamMemberEntry] = []
        let records = parseCSVRecords(csvString)

        // Skip header row
        guard records.count > 1 else { return [] }

        for columns in records.dropFirst() {
            if columns.count < 3 { continue }
            // Schema: name, team, email OR id, name, team, email OR name, team, email, manager
            let hasId = columns.count >= 4 && UUID(uuidString: columns[0]) != nil
            let id: UUID
            let name: String
            let teamName: String
            let email: String
            let managerEmail: String?

            if hasId {
                // New format with ID
                id = UUID(uuidString: columns[0])!
                name = columns[1]
                teamName = columns[2]
                email = columns[3]
                managerEmail = columns.count > 4 ? columns[4].trimmingCharacters(in: .whitespacesAndNewlines) : nil
            } else {
                // Legacy format without ID - generate deterministic UUID from name+email
                name = columns[0]
                teamName = columns[1]
                email = columns[2]
                managerEmail = columns.count > 3 ? columns[3].trimmingCharacters(in: .whitespacesAndNewlines) : nil
                // Use hash of name+email for deterministic UUID
                let seed = "\(name)|\(email)".lowercased()
                id = UUID(uuidString: deterministicUUID(from: seed)) ?? UUID()
            }

            let finalManagerEmail = (managerEmail?.isEmpty ?? true) ? nil : managerEmail
            let member = TeamMember(id: id, name: name, email: email)
            members.append(TeamMemberEntry(teamName: teamName, member: member, managerEmail: finalManagerEmail))
        }

        return members
    }

    /// Generates a deterministic UUID from a string seed
    private func deterministicUUID(from seed: String) -> String {
        let hash = seed.utf8.reduce(0) { ($0 &+ UInt64($1)) &* 16777619 }
        let part1 = String(format: "%08X", (hash >> 32) & 0xFFFFFFFF)
        let part2 = String(format: "%04X", (hash >> 16) & 0xFFFF)
        let part3 = String(format: "%04X", hash & 0xFFFF)
        let part4 = String(format: "%04X", (~hash >> 32) & 0xFFFF)
        let part5 = String(format: "%012X", hash & 0xFFFFFFFFFFFF)
        return "\(part1)-\(part2)-\(part3)-\(part4)-\(part5)"
    }

    // MARK: - Helpers

    private func parsePriority(_ string: String) -> ActivityPriority {
        switch string.lowercased() {
        case "p0": return .p0
        case "p1": return .p1
        case "p2": return .p2
        case "p3": return .p3
        default: return .p3
        }
    }

    /// RFC 4180 tokenizer over the whole document: handles quoted fields containing
    /// commas, escaped quotes ("") and line breaks, plus LF / CRLF / CR record separators.
    /// (Splitting on newlines first would break any multi-line description into
    /// garbage rows, which were then dropped and deleted on the next save.)
    func parseCSVRecords(_ text: String) -> [[String]] {
        var records: [[String]] = []
        var record: [String] = []
        var field = ""
        var insideQuotes = false

        let chars = Array(text)
        var i = 0

        func endField() {
            record.append(field.trimmingCharacters(in: .whitespacesAndNewlines))
            field = ""
        }

        func endRecord() {
            endField()
            records.append(record)
            record = []
        }

        while i < chars.count {
            let char = chars[i]

            if insideQuotes {
                if char == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        field.append("\"")
                        i += 1
                    } else {
                        insideQuotes = false
                    }
                } else {
                    field.append(char)
                }
            } else {
                switch char {
                case "\"":
                    insideQuotes = true
                case ",":
                    endField()
                case "\r\n", "\n", "\r":
                    // Swift treats "\r\n" as a single Character.
                    endRecord()
                default:
                    field.append(char)
                }
            }
            i += 1
        }

        // Final record without trailing newline
        if !field.isEmpty || !record.isEmpty {
            endRecord()
        }

        return records
    }

    private func escapeCSV(_ string: String, normalizeQuotes: Bool = true) -> String {
        var normalized = string
        if normalizeQuotes {
            // Normalize smart quotes to ASCII equivalents
            normalized = normalized
                .replacingOccurrences(of: "\u{2018}", with: "'")  // left single quote
                .replacingOccurrences(of: "\u{2019}", with: "'")  // right single quote
                .replacingOccurrences(of: "\u{201C}", with: "\"") // left double quote
                .replacingOccurrences(of: "\u{201D}", with: "\"") // right double quote
        }
        let escaped = normalized.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}
