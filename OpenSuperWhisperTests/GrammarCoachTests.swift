import GRDB
import XCTest
@testable import OpenSuperWhisper

private actor GrammarCoachDownloadSpy {
    private(set) var requestedModelID: String?

    func record(modelID: String) {
        requestedModelID = modelID
    }
}

@MainActor
final class GrammarCoachTests: XCTestCase {
    func testDecodeAnalysisParsesCompleteSchema() throws {
        let response = """
        {"corrected_text":"I want to know if it works.","positive_reinforcement":"Clear intent.","mistakes":[{"original_segment":"know it works","replacement":"know if it works","rule_type":"word_choice","explanation":"Use if to introduce an indirect yes/no question.","natural_alternative":"check whether it works"}]}
        """

        let analysis = try GrammarCoachService.decodeAnalysis(from: response)

        XCTAssertEqual(analysis.correctedText, "I want to know if it works.")
        XCTAssertEqual(analysis.mistakes.count, 1)
        XCTAssertEqual(analysis.mistakes[0].ruleType, .wordChoice)
    }

    func testDecodeAnalysisRejectsIncompleteJSON() {
        let response = "{\"corrected_text\":\"I want to know if it works.\",\"mistakes\":["

        XCTAssertThrowsError(try GrammarCoachService.decodeAnalysis(from: response))
    }

    func testPromptUsesAValidSingleRuleTypeExample() {
        let prompt = GrammarCoachService.makePrompt(for: "I are here.")

        XCTAssertTrue(prompt.contains("\"rule_type\":\"word_choice\""))
        XCTAssertTrue(prompt.contains("exactly one of: tense, article, preposition, agreement, word_choice"))
        XCTAssertFalse(prompt.contains("tense|article|preposition|agreement|word_choice"))
    }

    func testDispatchIfEnabledQueuesAnalysisOnlyWhenEnabled() {
        let recordingID = UUID()
        var queuedIDs: [UUID] = []
        var queuedTexts: [String] = []
        let enqueue: (UUID, String) -> Void = { id, text in
            queuedIDs.append(id)
            queuedTexts.append(text)
        }

        GrammarCoachService.dispatchIfEnabled(
            true,
            recordingID: recordingID,
            text: "Check this sentence. This is enough text.",
            enqueue: enqueue
        )

        GrammarCoachService.dispatchIfEnabled(
            false,
            recordingID: UUID(),
            text: "Disabled assistant should not queue this.",
            enqueue: enqueue
        )

        XCTAssertEqual(queuedIDs, [recordingID])
        XCTAssertEqual(queuedTexts, ["Check this sentence. This is enough text."])
    }

    func testDownloadingSelectedModelMarksItReady() async throws {
        let preferences = AppPreferences.shared
        let originalModel = preferences.grammarCoachModel
        let originalDownloadedModels = preferences.downloadedGrammarCoachModels
        let modelID = "test/grammar-coach-\(UUID().uuidString)"
        preferences.grammarCoachModel = modelID
        preferences.downloadedGrammarCoachModels = originalDownloadedModels.filter { $0 != modelID }
        defer {
            preferences.grammarCoachModel = originalModel
            preferences.downloadedGrammarCoachModels = originalDownloadedModels
        }

        let spy = GrammarCoachDownloadSpy()
        let viewModel = SettingsViewModel(downloadGrammarCoach: { requestedModelID, progress in
            await spy.record(modelID: requestedModelID)
            let modelProgress = Progress(totalUnitCount: 100)
            modelProgress.completedUnitCount = 40
            progress(modelProgress)
        })

        try await viewModel.downloadGrammarCoachModel()

        let requestedModelID = await spy.requestedModelID
        XCTAssertEqual(requestedModelID, modelID)
        XCTAssertTrue(viewModel.isGrammarCoachModelDownloaded)
        XCTAssertEqual(viewModel.grammarCoachModelDownloadProgress, 1)
        XCTAssertTrue(preferences.downloadedGrammarCoachModels.contains(modelID))
        XCTAssertFalse(viewModel.isDownloadingGrammarCoachModel)
    }

    func testDownloadFailureLeavesModelUnready() async {
        let preferences = AppPreferences.shared
        let originalModel = preferences.grammarCoachModel
        let originalDownloadedModels = preferences.downloadedGrammarCoachModels
        let modelID = "test/grammar-coach-failure-\(UUID().uuidString)"
        preferences.grammarCoachModel = modelID
        preferences.downloadedGrammarCoachModels = originalDownloadedModels.filter { $0 != modelID }
        defer {
            preferences.grammarCoachModel = originalModel
            preferences.downloadedGrammarCoachModels = originalDownloadedModels
        }

        let viewModel = SettingsViewModel(downloadGrammarCoach: { _, _ in
            throw TranscriptionError.processingFailed
        })

        do {
            try await viewModel.downloadGrammarCoachModel()
            XCTFail("Expected model setup failure")
        } catch {
            XCTAssertTrue(error is TranscriptionError)
        }

        XCTAssertFalse(viewModel.isGrammarCoachModelDownloaded)
        XCTAssertFalse(viewModel.isDownloadingGrammarCoachModel)
        XCTAssertFalse(preferences.downloadedGrammarCoachModels.contains(modelID))
    }

    func testAnalysisReportsWhenSelectedModelIsNotSetUp() async {
        let preferences = AppPreferences.shared
        let originalModel = preferences.grammarCoachModel
        let originalEnabled = preferences.isGrammarCoachEnabled
        let originalDownloadedModels = preferences.downloadedGrammarCoachModels
        let modelID = "test/grammar-coach-missing-\(UUID().uuidString)"
        preferences.grammarCoachModel = modelID
        preferences.isGrammarCoachEnabled = true
        preferences.downloadedGrammarCoachModels = originalDownloadedModels.filter { $0 != modelID }
        AppErrorCenter.shared.issue = nil
        defer {
            preferences.grammarCoachModel = originalModel
            preferences.isGrammarCoachEnabled = originalEnabled
            preferences.downloadedGrammarCoachModels = originalDownloadedModels
            AppErrorCenter.shared.issue = nil
        }

        await GrammarCoachService.shared.analyze(
            recordingID: UUID(),
            text: "This is a sufficiently long dictation for the grammar coach."
        )

        XCTAssertEqual(AppErrorCenter.shared.issue?.title, "Grammar was not checked")
        XCTAssertTrue(AppErrorCenter.shared.issue?.message.contains("model is not set up") == true)
        XCTAssertTrue(AppErrorCenter.shared.issue?.message.contains("download the selected model") == true)
    }

    func testGrammarFeedbackSavesAndFetchesFromMigratedTable() async throws {
        let store = try RecordingStore(databaseQueue: DatabaseQueue())
        let recordingID = UUID()
        let recording = Recording(
            id: recordingID,
            timestamp: Date(),
            fileName: Recording.fileName(for: recordingID),
            transcription: "A test transcription.",
            duration: 1,
            status: .completed,
            progress: 1,
            sourceFileURL: nil
        )
        try await store.addRecordingSync(recording)

        let analysis = GrammarAnalysisResult(
            correctedText: "A test transcription.",
            positiveReinforcement: "Clear sentence.",
            mistakes: []
        )
        let feedback = try GrammarFeedbackRecord(
            recordingID: recordingID,
            originalText: recording.transcription,
            analysis: analysis
        )
        try await store.saveGrammarFeedback(feedback)

        let savedFeedback = try await store.fetchGrammarFeedback(for: recordingID)
        XCTAssertEqual(savedFeedback?.id, feedback.id)
        XCTAssertEqual(savedFeedback?.correctedText, analysis.correctedText)
    }
}
