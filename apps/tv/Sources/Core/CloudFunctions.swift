import Foundation

enum CloudFunctions {
    static func call(_ name: String, data: [String: Any], idToken: String, http: CloudHTTP) async throws -> [String: Any] {
        var request = URLRequest(url: CloudConfig.functionURL(name))
        request.httpMethod = "POST"
        request.timeoutInterval = name == "designGenerate" ? 300 : 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        AppCheck.apply(await AppCheck.limitedUseToken(http: http), to: &request)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["data": data])
        let (body, response) = try await http.send(request)
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        guard (200..<300).contains(response.statusCode) else {
            let error = json["error"] as? [String: Any]
            let code = (error?["details"] as? [String: Any])?["code"] as? String
            if code == "api-key-missing" {
                throw CloudError.server(response.statusCode, "Set up your Google Maps key first in Landscape Logics on the web or Windows.")
            }
            throw CloudError.server(response.statusCode, (error?["message"] as? String) ?? "Cloud Function \(name) failed.")
        }
        return json["result"] as? [String: Any] ?? [:]
    }

    static func mapsKey(idToken: String, http: CloudHTTP) async throws -> String {
        let result = try await call("mapsKey", data: [:], idToken: idToken, http: http)
        let key = (result["key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !key.isEmpty else { throw CloudError.server(200, "The server sent no Google Maps key.") }
        return key
    }

    static func aiLocalConfigStatus(idToken: String, http: CloudHTTP) async throws -> (configured: Bool, baseUrl: String, last4: String) {
        let result = try await call("aiLocalConfigStatus", data: [:], idToken: idToken, http: http)
        return (
            result["configured"] as? Bool ?? false,
            result["baseUrl"] as? String ?? "",
            result["last4"] as? String ?? ""
        )
    }

    static func designGenerate(model: String, system: String, schema: [String: Any], contents: [[String: Any]], idToken: String, http: CloudHTTP) async throws -> String {
        let result = try await call("designGenerate", data: [
            "model": model,
            "systemInstruction": system,
            "responseSchema": schema,
            "thinking": model == "gemini-3.8-flash",
            "contents": contents,
        ], idToken: idToken, http: http)
        let text = result["text"] as? String ?? ""
        guard !text.isEmpty else { throw CloudError.server(200, "Gemini returned no answer.") }
        return text
    }
}

enum DesignAI {
    static let defaultModel = "gemini-3.1-flash-lite"
    static let fallbacks = ["gemini-3.1-flash-lite", "gemini-3.5-flash-lite", "gemini-3.8-flash"]

    static let planSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "brief": ["type": "string"],
            "options": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "tier": ["type": "string", "enum": ["good", "better", "best", "custom"]],
                        "name": ["type": "string"],
                        "summary": ["type": "string"],
                        "scope": ["type": "array", "items": ["type": "string"]],
                        "budget": ["type": "number"],
                    ],
                    "required": ["tier", "name", "summary", "scope", "budget"],
                ],
            ],
        ],
        "required": ["brief", "options"],
    ]

    static let system = """
    You are the design assistant inside Landscape Logics, a 3D landscape and outdoor living design app used by a landscape company to design for and sell to homeowners.
    Write proposal options from the site photo, the Field visit brief and the chosen style preset. Do not invent measurements that were not given.
    """

    static func prompt(brief: String, style: String, projectName: String, address: String) -> String {
        """
        Write proposal options for this property. Do not edit anything yet; another step will build each option.
        Options wanted: exactly 3, one for each of these tiers, in this order: good, better, best.
        Style preset: \(style).
        Project: \(projectName). Address: \(address).
        Customer input (from the site visit / client conversation):
        \"\"\"
        \(brief.isEmpty ? "(none given: propose a balanced backyard upgrade)" : brief)
        \"\"\"
        """
    }
}
