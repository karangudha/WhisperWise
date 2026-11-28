import Foundation
import MLXLLM
import MLXLMCommon
import MLXHuggingFace
import HuggingFace
import Tokenizers

actor MLXLLMRunner {
    static let shared = MLXLLMRunner()

    private var modelContainer: ModelContainer?
    private var loadedModelID: String?
    private var idleUnloadTask: Task<Void, Never>?

    func downloadModel(
        modelID: String,
        progress: @Sendable @escaping (Progress) -> Void
    ) async throws {
        print("[GrammarCoach][Model] Starting download/setup for \(modelID)")
        idleUnloadTask?.cancel()
        modelContainer = nil
        loadedModelID = nil
        let container = try await LLMModelFactory.shared.loadContainer(
            from: #hubDownloader(),
            using: #huggingFaceTokenizerLoader(),
            configuration: ModelConfiguration(id: modelID),
            progress: .download(progress)
        )
        modelContainer = container
        loadedModelID = modelID
        print("[GrammarCoach][Model] Download/setup completed for \(modelID)")
        scheduleUnload()
    }

    func generate(prompt: String, modelID: String) async throws -> String {
        idleUnloadTask?.cancel()
        let container: ModelContainer
        if let modelContainer, loadedModelID == modelID {
            container = modelContainer
        } else {
            self.modelContainer = nil
            loadedModelID = nil
            print("[GrammarCoach][Model] Loading \(modelID) for analysis")
            container = try await LLMModelFactory.shared.loadContainer(
                from: #hubDownloader(),
                using: #huggingFaceTokenizerLoader(),
                configuration: ModelConfiguration(id: modelID),
                progress: .download { progress in
                    print("[GrammarCoach][Model] Auto-download progress: \(progress.fractionCompleted)")
                }
            )
            modelContainer = container
            loadedModelID = modelID
            print("[GrammarCoach][Model] Loaded \(modelID)")
        }

        defer { scheduleUnload() }
        let input = try await container.prepare(input: UserInput(prompt: prompt))
        let stream = try await container.generate(
            input: input,
            parameters: GenerateParameters(maxTokens: 2048, temperature: 0.1)
        )
        var result = ""
        for await event in stream {
            if Task.isCancelled { break }
            if case .chunk(let text) = event {
                result += text
            }
        }
        return result
    }

    private func scheduleUnload() {
        idleUnloadTask?.cancel()
        idleUnloadTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            await self?.unload()
        }
    }

    private func unload() {
        modelContainer = nil
        loadedModelID = nil
        idleUnloadTask = nil
    }
}
