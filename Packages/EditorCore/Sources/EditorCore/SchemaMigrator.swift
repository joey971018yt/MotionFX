import Foundation

public enum SchemaMigrationError: Error, Sendable, Equatable {
    case unsupportedFutureVersion(found: Int, supported: Int)
    case invalidJSONStructure(String)
}

public struct SchemaMigrationReport: Sendable, Equatable {
    public let originalVersion: Int
    public let migratedVersion: Int
    public let appliedSteps: [String]

    public init(originalVersion: Int, migratedVersion: Int, appliedSteps: [String]) {
        self.originalVersion = originalVersion
        self.migratedVersion = migratedVersion
        self.appliedSteps = appliedSteps
    }
}

/// 專案資料結構版本遷移器（v1 -> v2 -> ...）。
public enum SchemaMigrator {
    public static let currentSchemaVersion = Project.currentSchemaVersion

    public static func migrateIfNeeded(projectData: Data) throws -> (project: Project, report: SchemaMigrationReport) {
        let jsonObject = try JSONSerialization.jsonObject(with: projectData)
        guard var dict = jsonObject as? [String: Any] else {
            throw SchemaMigrationError.invalidJSONStructure("Root JSON must be an object")
        }

        let originalVersion = (dict["schemaVersion"] as? Int) ?? 1
        if originalVersion > currentSchemaVersion {
            throw SchemaMigrationError.unsupportedFutureVersion(
                found: originalVersion,
                supported: currentSchemaVersion
            )
        }

        var currentVersion = originalVersion
        var appliedSteps: [String] = []

        // 預留未來遷移步驟（例如 while currentVersion < currentSchemaVersion）
        if currentVersion < 1 {
            dict["schemaVersion"] = 1
            currentVersion = 1
            appliedSteps.append("v0->v1: initialized schemaVersion")
        }

        let normalizedData = try JSONSerialization.data(withJSONObject: dict)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let project = try decoder.decode(Project.self, from: normalizedData)
        let report = SchemaMigrationReport(
            originalVersion: originalVersion,
            migratedVersion: currentVersion,
            appliedSteps: appliedSteps
        )
        return (project, report)
    }

    public static func encodeProject(_ project: Project, prettyPrinted: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if prettyPrinted {
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        }
        return try encoder.encode(project)
    }
}
