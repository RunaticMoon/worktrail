// 상세 리포트(일간·주간·월간·분기·연간)의 AI 출력 형식. PerformanceDraft의 필수 Codable 필드와 일치해야 한다.
// 사실 검증은 PerformanceValidator가 수행한다.
enum PerformanceOutputSchema {
    static let schema: JSONValue = object([
        "schemaVersion": .object(["type": .string("integer"), "enum": .array([.number(1)])]),
        "jobType": .object(["type": .string("string"), "enum": .array([.string("performance_report")])]),
        "periodType": choice(PeriodType.allCases.map(\.rawValue)),
        "title": string,
        "sections": array(of: object([
            "heading": string,
            "projectIds": array(of: string),
            "items": array(of: object([
                "itemId": string,
                "taskIds": array(of: string),
                "projectIds": array(of: string),
                "kind": choice(["activity", "state", "discussion", "plan", "unknown"]),
                "text": string,
                "evidenceIds": array(of: string),
            ])),
        ])),
        "missingEvidence": array(of: object(["taskId": string, "field": string, "reason": string])),
        "warnings": array(of: string),
    ])

    private static let string: JSONValue = .object(["type": .string("string")])

    private static func choice(_ values: [String]) -> JSONValue {
        .object(["type": .string("string"), "enum": .array(values.map { .string($0) })])
    }

    private static func array(of item: JSONValue) -> JSONValue {
        .object(["type": .string("array"), "items": item])
    }

    private static func object(_ properties: [String: JSONValue]) -> JSONValue {
        .object([
            "type": .string("object"),
            "properties": .object(properties),
            "required": .array(properties.keys.sorted().map { .string($0) }),
            "additionalProperties": .bool(false),
        ])
    }
}
