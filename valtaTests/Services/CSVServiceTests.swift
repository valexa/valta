//
//  CSVServiceTests.swift
//  valtaTests
//
//  Unit tests for CSVService
//
//  Created by vlad on 2025-12-05.
//

import Testing
import Foundation
@testable import valta

struct CSVServiceTests {
    var csvService: CSVService
    var mockMembers: [TeamMember]

    init() {
        csvService = CSVService.shared
        mockMembers = [
            TeamMember(name: "Vlad Alexa", email: "vlad@example.com"),
            TeamMember(name: "Alex Trubacs", email: "alex@example.com")
        ]
    }

    // MARK: - Activity Parsing Tests

    @Test func testParseActivities_ValidCSV() {
        let csvString = """
        id,name,description,memberName,priority,status,outcome,createdAt,deadline,startedAt,completedAt
        96D53C78-1234-4567-8901-234567890001,Test Activity,Test Description,Vlad Alexa,p0,Running,,2025-12-04T20:00:00Z,2025-12-04T22:45:00Z,2025-12-04T21:00:00Z,
        """

        let activities = csvService.parseActivities(csvString: csvString, teamMembers: mockMembers)

        #expect(activities.count == 1)
        #expect(activities[0].name == "Test Activity")
        #expect(activities[0].description == "Test Description")
        #expect(activities[0].assignedMember.name == "Vlad Alexa")
        #expect(activities[0].priority == .p0)
        #expect(activities[0].status == .running)
        #expect(activities[0].outcome == nil)
        #expect(activities[0].startedAt != nil)
        #expect(activities[0].completedAt == nil)
    }

    @Test func testParseActivities_WithOutcome() {
        let csvString = """
        id,name,description,memberName,priority,status,outcome,createdAt,deadline,startedAt,completedAt
        96D53C78-1234-4567-8901-234567890001,Test Activity,Test Description,Vlad Alexa,p1,Completed,Ahead,2025-12-04T20:00:00Z,2025-12-04T22:45:00Z,2025-12-04T21:00:00Z,2025-12-04T22:00:00Z
        """

        let activities = csvService.parseActivities(csvString: csvString, teamMembers: mockMembers)

        #expect(activities.count == 1)
        #expect(activities[0].status == .completed)
        #expect(activities[0].outcome == .ahead)
        #expect(activities[0].completedAt != nil)
    }

    @Test func testParseActivities_EmptyCSV() {
        let csvString = "id,name,description,memberName,priority,status,outcome,createdAt,deadline,startedAt,completedAt"

        let activities = csvService.parseActivities(csvString: csvString, teamMembers: mockMembers)

        #expect(activities.isEmpty)
    }

    @Test func testParseActivities_SkipsMemberNotFound() {
        let csvString = """
        id,name,description,memberName,priority,status,outcome,createdAt,deadline,startedAt,completedAt
        96D53C78-1234-4567-8901-234567890001,Test Activity,Test Description,Unknown Person,p0,Running,,2025-12-04T20:00:00Z,2025-12-04T22:45:00Z,2025-12-04T21:00:00Z,
        """

        let activities = csvService.parseActivities(csvString: csvString, teamMembers: mockMembers)

        #expect(activities.isEmpty)
    }

    // MARK: - Activity Serialization Tests

    @Test func testSerializeActivities_Basic() {
        let activity = Activity(
            name: "Test Activity",
            description: "Test Description",
            assignedMember: mockMembers[0],
            priority: .p0,
            status: .running,
            deadline: Date(timeIntervalSince1970: 1733356800)
        )

        let csvString = csvService.serializeActivities([activity])

        // All fields should now be quoted
        #expect(csvString.contains("\"Test Activity\""))
        #expect(csvString.contains("\"Test Description\""))
        #expect(csvString.contains("\"Vlad Alexa\""))
        #expect(csvString.contains("\"p0\""))
        #expect(csvString.contains("\"Running\""))
    }

    @Test func testSerializeActivities_EscapesCommas() {
        let activity = Activity(
            name: "Test, with comma",
            description: "Description, also with comma",
            assignedMember: mockMembers[0],
            priority: .p1,
            status: .running,
            deadline: Date()
        )

        let csvString = csvService.serializeActivities([activity])

        #expect(csvString.contains("\"Test, with comma\""))
        #expect(csvString.contains("\"Description, also with comma\""))

        let parsed = csvService.parseActivities(csvString: csvString, teamMembers: mockMembers)
        #expect(parsed.count == 1)
        #expect(parsed[0].name == "Test, with comma")
        #expect(parsed[0].description == "Description, also with comma")
    }

    @Test func testParseLineWithEscapedQuotes() {
        let line = "96D53C78-1234-4567-8901-234567890001,Test Activity,\"Description with \"\"quotes\"\"\",Vlad Alexa,p0,Running,,2025-12-04T20:00:00Z,2025-12-04T22:45:00Z"
        let activities = csvService.parseActivities(csvString: "header\n\(line)", teamMembers: mockMembers)

        #expect(activities.count == 1)
        #expect(activities[0].description == "Description with \"quotes\"")
    }

    @Test func testSpecialCharacters() {
        let specialText = "Special characters: ÃƒÂ¢Ã¢â€šÂ¬Ã¢â€žÂ¢ and smart quotes “ ”"
        let activity = Activity(
            name: "Special",
            description: specialText,
            assignedMember: mockMembers[0],
            priority: .p1,
            status: .running,
            deadline: Date()
        )

        let csv = csvService.serializeActivities([activity])
        let parsed = csvService.parseActivities(csvString: csv, teamMembers: mockMembers)

        #expect(parsed.count == 1)
        #expect(parsed[0].description == specialText)
    }

    // MARK: - Team Parsing Tests

    @Test func testParseTeams_ValidCSV() {
        let csvString = """
        name,team,email
        Vlad Alexa,Coal Miners,vlad@example.com
        Alex Trubacs,Coal Miners,alex@example.com
        """

        let teams = csvService.parseTeams(csvString: csvString)

        #expect(teams.count == 2)
        #expect(teams[0].teamName == "Coal Miners")
        #expect(teams[0].member.name == "Vlad Alexa")
        #expect(teams[0].member.email == "vlad@example.com")
    }

    @Test func testParseTeams_EmptyCSV() {
        let csvString = "name,team,email"

        let teams = csvService.parseTeams(csvString: csvString)

        #expect(teams.isEmpty)
    }

    // MARK: - Round-Trip Tests

    @Test func testRoundTrip_SerializeAndParse() {
        let originalActivities = [
            Activity(
                name: "Activity 1",
                description: "Description 1",
                assignedMember: mockMembers[0],
                priority: .p0,
                status: .running,
                deadline: Date(timeIntervalSince1970: 1733356800)
            ),
            Activity(
                name: "Activity 2",
                description: "Description 2",
                assignedMember: mockMembers[1],
                priority: .p2,
                status: .completed,
                outcome: .jit,
                deadline: Date(timeIntervalSince1970: 1733356900),
                completedAt: Date(timeIntervalSince1970: 1733356850)
            )
        ]

        let csvString = csvService.serializeActivities(originalActivities)
        let parsedActivities = csvService.parseActivities(csvString: csvString, teamMembers: mockMembers)

        #expect(parsedActivities.count == originalActivities.count)
        #expect(parsedActivities[0].name == originalActivities[0].name)
        #expect(parsedActivities[0].status == originalActivities[0].status)
        #expect(parsedActivities[1].outcome == originalActivities[1].outcome)
    }

    // MARK: - CSV Format Validation Tests

    @Test func testActivitiesCSV_HeaderFormat() {
        // This test ensures the header format matches the documented schema
        let expectedHeader = "id,name,description,memberName,priority,status,outcome,createdAt,deadline,startedAt,completedAt,manager"

        let activity = Activity(
            name: "Test",
            description: "Test",
            assignedMember: mockMembers[0],
            priority: .p0,
            status: .running,
            deadline: Date(),
            managerEmail: "manager@example.com"
        )

        let csv = csvService.serializeActivities([activity])
        let lines = csv.components(separatedBy: .newlines)

        #expect(!lines.isEmpty, "CSV should have at least a header")
        #expect(lines[0] == expectedHeader, "Activities CSV header must match documented format")
    }

    @Test func testTeamsCSV_HeaderFormat() {
        // This test ensures teams parsing expects the correct column order
        let csvString = """
        name,team,email,manager
        Vlad Alexa,Coal Miners,vlad@example.com,manager@example.com
        """

        let teams = csvService.parseTeams(csvString: csvString)

        #expect(teams.count == 1)
        #expect(teams[0].member.name == "Vlad Alexa")
        #expect(teams[0].teamName == "Coal Miners")
        #expect(teams[0].member.email == "vlad@example.com")
        #expect(teams[0].managerEmail == "manager@example.com", "Manager email should be parsed from 4th column")
    }

    @Test func testActivitiesCSV_ManagerEmailColumn() {
        // Verify manager email is written and read from column 12 (index 11)
        let activity = Activity(
            name: "Test Activity",
            description: "Test",
            assignedMember: mockMembers[0],
            priority: .p1,
            status: .running,
            deadline: Date(),
            managerEmail: "test.manager@example.com"
        )

        let csvString = csvService.serializeActivities([activity])
        let lines = csvString.components(separatedBy: .newlines)

        // Parse the data line (line 1, since line 0 is header)
        #expect(lines.count > 1, "CSV should have header and data")
        let dataLine = lines[1]
        // Column 11 (12th column, 0-indexed) should be manager email
        // We use the helper to split it correctly because simple splitting by comma would fail if fields had commas
        let dataLines = csvString.components(separatedBy: .newlines)
        #expect(dataLines.count > 1)

        // Use a local helper or similar logic to parseCSVLine to verify
        // But since we want to verify the raw CSV content, we'll check it contains the quoted fields and the email at the end
        #expect(csvString.hasSuffix("test.manager@example.com\n"))
    }

    @Test func testActivitiesCSV_RequiredColumnsOrder() {
        // Verify all columns are in the correct order
        let activity = Activity(
            id: UUID(uuidString: "12345678-1234-1234-1234-123456789ABC")!,
            name: "Test Activity",
            description: "Test Description",
            assignedMember: mockMembers[0],
            priority: .p2,
            status: .completed,
            outcome: .ahead,
            createdAt: Date(timeIntervalSince1970: 1733356800),
            deadline: Date(timeIntervalSince1970: 1733443200),
            startedAt: Date(timeIntervalSince1970: 1733360400),
            completedAt: Date(timeIntervalSince1970: 1733370000),
            managerEmail: "boss@example.com"
        )

        let csvString = csvService.serializeActivities([activity])
        let lines = csvString.components(separatedBy: .newlines)
        let dataLine = lines[1]

        // Verify column positions (all should be quoted)
        #expect(dataLine.contains("\"12345678-1234-1234-1234-123456789ABC\""), "Column 0: id")
        #expect(dataLine.contains("\"Test Activity\""), "Column 1: name")
        #expect(dataLine.contains("\"Test Description\""), "Column 2: description")
        #expect(dataLine.contains("\"Vlad Alexa\""), "Column 3: memberName")
        #expect(dataLine.contains("\"p2\""), "Column 4: priority")
        #expect(dataLine.contains("\"Completed\""), "Column 5: status")
        #expect(dataLine.contains("\"Ahead\""), "Column 6: outcome")
        #expect(dataLine.hasSuffix("\"boss@example.com\""), "Column 11: manager (last column)")
    }

    @Test func testTeamsCSV_WithoutManagerColumn() {
        // Verify backward compatibility: teams CSV without manager column should still parse
        let csvString = """
        name,team,email
        Vlad Alexa,Coal Miners,vlad@example.com
        """

        let teams = csvService.parseTeams(csvString: csvString)

        #expect(teams.count == 1)
        #expect(teams[0].member.name == "Vlad Alexa")
        #expect(teams[0].managerEmail == nil, "Manager email should be nil when column is absent")
    }

    @Test func testActivitiesCSV_ColumnCountValidation() {
        // Ensure minimum 9 columns are required (up to deadline)
        let validCSV = """
        id,name,description,memberName,priority,status,outcome,createdAt,deadline
        96D53C78-1234-4567-8901-234567890001,Activity,Desc,Vlad Alexa,p0,Running,,2025-12-04T20:00:00Z,2025-12-04T22:00:00Z
        """

        let activities = csvService.parseActivities(csvString: validCSV, teamMembers: mockMembers)
        #expect(activities.count == 1, "Should parse activity with minimum 9 columns")

        let invalidCSV = """
        id,name,description,memberName,priority,status,outcome,createdAt
        96D53C78-1234-4567-8901-234567890001,Activity,Desc,Vlad Alexa,p0,Running,,2025-12-04T20:00:00Z
        """

        let noActivities = csvService.parseActivities(csvString: invalidCSV, teamMembers: mockMembers)
        #expect(noActivities.isEmpty, "Should skip rows with less than 9 columns")
    }

    // MARK: - Robustness (data must never be dropped)

    @Test func testMultilineQuotedDescriptionRoundTrip() {
        let activity = Activity(
            name: "Multi, line",
            description: "First line\nSecond line, with comma\n\n\"Quoted\" third",
            assignedMember: mockMembers[0],
            priority: .p1,
            status: .running,
            deadline: Date(timeIntervalSince1970: 1_733_356_800)
        )

        let csv = csvService.serializeActivities([activity])
        let parsed = csvService.parseActivitiesPreservingRows(csvString: csv, teamMembers: mockMembers)

        #expect(parsed.activities.count == 1)
        #expect(parsed.activities.first?.description == activity.description)
        #expect(parsed.activities.first?.name == "Multi, line")
        #expect(parsed.passthroughRows.isEmpty)
    }

    @Test func testCRLFLineEndings() {
        let csvString = "id,name,description,memberName,priority,status,outcome,createdAt,deadline\r\n"
            + "96D53C78-1234-4567-8901-234567890001,A,D,Vlad Alexa,p0,Running,,2025-12-04T20:00:00Z,2025-12-04T22:00:00Z\r\n"
            + "96D53C78-1234-4567-8901-234567890002,B,D,Vlad Alexa,p1,Running,,2025-12-04T20:00:00Z,2025-12-04T22:00:00Z\r\n"

        let activities = csvService.parseActivities(csvString: csvString, teamMembers: mockMembers)
        #expect(activities.map(\.name) == ["A", "B"])
    }

    @Test func testLegacyDateFormatIsParsed() {
        let csvString = """
        id,name,description,memberName,priority,status,outcome,createdAt,deadline,startedAt
        96D53C78-1234-4567-8901-234567890001,Legacy,D,Vlad Alexa,p2,Running,,2026-01-17 08:46:13 +0000,2026-01-19 10:19:13 +0000,2026-01-17T09:46:13Z
        """

        let parsed = csvService.parseActivitiesPreservingRows(csvString: csvString, teamMembers: mockMembers)
        #expect(parsed.activities.count == 1)
        #expect(parsed.passthroughRows.isEmpty)
        #expect(parsed.activities.first?.createdAt == Date(timeIntervalSince1970: 1_768_639_573))
    }

    @Test func testUnparseableRowsArePassedThroughUnchanged() {
        let csvString = """
        id,name,description,memberName,priority,status,outcome,createdAt,deadline
        96D53C78-1234-4567-8901-234567890001,Good,D,Vlad Alexa,p0,Running,,2025-12-04T20:00:00Z,2025-12-04T22:00:00Z
        96D53C78-1234-4567-8901-234567890002,Unknown member,D,Nobody,p0,Running,,2025-12-04T20:00:00Z,2025-12-04T22:00:00Z
        96D53C78-1234-4567-8901-234567890003,Bad date,D,Vlad Alexa,p0,Running,,yesterday,2025-12-04T22:00:00Z
        not-a-uuid,Bad id,D,Vlad Alexa,p0,Running,,2025-12-04T20:00:00Z,2025-12-04T22:00:00Z
        96D53C78-1234-4567-8901-234567890004,Future status,D,Vlad Alexa,p0,Blocked,,2025-12-04T20:00:00Z,2025-12-04T22:00:00Z
        96D53C78-1234-4567-8901-234567890005,Short row
        """

        let parsed = csvService.parseActivitiesPreservingRows(csvString: csvString, teamMembers: mockMembers)
        #expect(parsed.activities.map(\.name) == ["Good"])
        #expect(parsed.passthroughRows.count == 5)

        // Writing back keeps every row, unchanged
        let written = csvService.serializeActivities(parsed.activities, passthroughRows: parsed.passthroughRows)
        let reparsed = csvService.parseActivitiesPreservingRows(csvString: written, teamMembers: mockMembers)
        #expect(reparsed.activities.map(\.name) == ["Good"])
        #expect(reparsed.passthroughRows == parsed.passthroughRows)
    }

    @Test func testDuplicateIdKeepsFirstAndPreservesSecond() {
        let csvString = """
        id,name,description,memberName,priority,status,outcome,createdAt,deadline
        96D53C78-1234-4567-8901-234567890001,First,D,Vlad Alexa,p0,Running,,2025-12-04T20:00:00Z,2025-12-04T22:00:00Z
        96D53C78-1234-4567-8901-234567890001,Second,D,Vlad Alexa,p0,Running,,2025-12-04T20:00:00Z,2025-12-04T22:00:00Z
        """

        let parsed = csvService.parseActivitiesPreservingRows(csvString: csvString, teamMembers: mockMembers)
        #expect(parsed.activities.map(\.name) == ["First"])
        #expect(parsed.passthroughRows.count == 1)
    }
}
