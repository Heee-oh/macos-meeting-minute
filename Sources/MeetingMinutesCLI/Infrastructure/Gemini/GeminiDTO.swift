import Foundation

struct GeminiFileEnvelope: Decodable {
    let file: GeminiFile
}

struct GeminiFile: Decodable {
    let name: String
    let uri: String
    let mimeType: String
    let state: String?
}

struct GeminiInteractionResponse: Decodable {
    struct TextOutput: Decodable {
        let type: String?
        let text: String?
    }

    struct Step: Decodable {
        let type: String?
        let content: [TextOutput]?
    }

    let outputText: String?
    let outputs: [TextOutput]?
    let steps: [Step]?

    var resolvedText: String? {
        if let outputText, !outputText.isEmpty {
            return outputText
        }

        let output = outputs?
            .filter { $0.type == nil || $0.type == "text" }
            .compactMap(\.text)
            .joined()
        if let output, !output.isEmpty {
            return output
        }

        let relevantSteps = steps?.filter {
            $0.type == "model_output" || $0.type == nil
        } ?? []
        let stepContents: [TextOutput] = relevantSteps.flatMap { $0.content ?? [] }
        let textContents = stepContents.filter {
            $0.type == nil || $0.type == "text"
        }
        let stepOutput = textContents.compactMap(\.text).joined()
        return stepOutput.isEmpty ? nil : stepOutput
    }
}
