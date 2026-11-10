import Foundation
import Combine
import os
import Testing
import AVFoundation
@testable import Hireva

@Suite(.serialized)
@MainActor
struct ManualCaptureTests {
    @Test(.timeLimit(.minutes(1))) func cancelledCaptureIgnoresLateRecognitionCallbacks() async throws {
        resetMockHooks(); defer { resetMockHooks() }
        let database = try makeTemporaryDatabase()
        try await setupOnboardingData(database: database)
        let app = try makeAppState(database: database, client: TrackingLLMClient(), permissionService: MockPermissionService())
        do {
            let registered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
            defer { registered.continuation.finish() }
            var finalCallback: ((String) -> Void)?
            ManualQuestionTranscriptionService.mockStartTranscription = { _, final, _ in
                finalCallback = final
                registered.continuation.yield(())
            }
            ManualQuestionCaptureService.mockStartCapture = { _, _, _ in }
            var settings = app.settings; settings.manualCaptureSource = .microphone; app.saveSettings(settings)
            app.startManualCapture()
            _ = try await TestEventWaitTrace(label: "manual.cancelled-callback")
                .nextEvent(in: registered.stream, event: "actual-callbacks-registered")
            let startup = app.manualCaptureController.startupTask
            app.cancelManualCapture()
            let lateCallback = try #require(finalCallback)
            lateCallback("DELETED_MANUAL_CALLBACK_CANARY")
            await startup?.value
            #expect(app.manualCaptureTranscript.isEmpty)
            #expect(app.manualCaptureState == .idle)
            #expect(app.currentSuggestion == nil)
        } catch {
            await app.shutdownForTesting()
            throw error
        }
        await app.shutdownForTesting()
    }

    @Test(arguments: [false, true]) func localManualModeUsesFrozenDecisionWithoutCloudOrDurableTemporarySession(saveHistory: Bool) async throws {
        resetMockHooks(); defer { resetMockHooks() }
        let database = try makeTemporaryDatabase()
        let remote = TrackingLLMClient()
        let app = try makeAppState(database: database, client: remote, permissionService: MockPermissionService())
        do {
            app.answerProviderModeOverride = .localQwenPrimary
            app.localLLMProviderOverride = ManualLocalProvider()
            var settings = app.settings; settings.saveTranscriptsLocally = saveHistory; app.saveSettings(settings)
            app.manualCaptureState = .transcriptReady
            app.manualCaptureTranscript = "Explain database transactions and atomicity."
            app.sendManualCaptureToAI()
            if !saveHistory {
                try await waitUntil("manual decision frozen") { app.lastDetectedQuestion?.taskDescriptor?.decision != nil }
                settings.saveTranscriptsLocally = true
                app.saveSettings(settings)
            }
            try await waitUntil("local manual answer") { app.manualCaptureState == .suggestionReady }
            #expect(remote.chatCallsCount == 0)
            #expect(app.lastDetectedQuestion?.isLocal == true)
            #expect(app.lastDetectedQuestion?.providerKind == .ollamaLocal)
            #expect(app.lastDetectedQuestion?.modelName == app.selectedQwenModelName)
            #expect(app.lastDetectedQuestion?.taskDescriptor?.decision?.routerVersion == InterviewQuestionRouter.version)
            #expect(app.manualCaptureSuggestion?.sayFirst.contains("atomic") == true)
            #expect(app.transcriptSegments.last?.speaker == .unknown)
            let session = try #require(app.currentSession)
            if saveHistory {
                try await waitUntil("manual local row committed") { ((try? app.suggestionRepository.suggestions(sessionID: session.id).count) ?? 0) == 1 }
                #expect(try app.sessionRepository.session(id: session.id) != nil)
                #expect(try app.suggestionRepository.questions(sessionID: session.id).count == 1)
                let row = try #require(app.suggestionRepository.suggestions(sessionID: session.id).first)
                #expect(try app.suggestionRepository.questions(sessionID: session.id).first(where: { $0.id == row.questionID })?.taskDescriptor?.decision?.routerVersion == InterviewQuestionRouter.version)
            } else {
                #expect(try app.sessionRepository.session(id: session.id) == nil)
                #expect(try app.suggestionRepository.questions(sessionID: session.id).isEmpty)
                #expect(try app.suggestionRepository.suggestions(sessionID: session.id).isEmpty)
            }
            app.manualCaptureState = .suggestionReady
            app.sendManualCaptureToAI()
            #expect(app.manualCaptureSuggestion == nil)
            app.cancelManualCapture()
        } catch {
            await app.shutdownForTesting()
            throw error
        }
        await app.shutdownForTesting()
    }

    @Test func retryRecordingCancelsAnUnfinishedProviderAndInvalidatesCapture() async throws {
        resetMockHooks(); defer { resetMockHooks() }
        let database = try makeTemporaryDatabase()
        let app = try makeAppState(database: database, client: TrackingLLMClient(), permissionService: MockPermissionService())
        do {
            app.answerProviderModeOverride = .localQwenPrimary
            app.localLLMProviderOverride = ManualLocalProvider()
            app.manualCaptureState = .transcriptReady
            app.manualCaptureTranscript = "Explain database transactions and atomicity."
            app.sendManualCaptureToAI()
            try await waitUntil("manual request active") { app.currentGenerationID != nil }
            let oldRevision = app.manualCaptureRevision
            app.retryManualCapture()
            try await Task.sleep(for: .milliseconds(300))
            #expect(app.manualCaptureRevision > oldRevision)
            #expect(app.currentGenerationID == nil)
            #expect(app.manualCaptureState == .idle)
            #expect(app.manualCaptureSuggestion == nil)
            #expect(app.manualCaptureTranscript.isEmpty)
        } catch {
            await app.shutdownForTesting()
            throw error
        }
        await app.shutdownForTesting()
    }

    @Test func newManualOperationAfterOptInDoesNotResaveTemporaryHistory() async throws {
        resetMockHooks(); defer { resetMockHooks() }
        let database = try makeTemporaryDatabase()
        let app = try makeAppState(database: database, client: TrackingLLMClient(), permissionService: MockPermissionService())
        do {
            app.answerProviderModeOverride = .localQwenPrimary
            app.localLLMProviderOverride = ManualLocalProvider()
            var settings = app.settings; settings.saveTranscriptsLocally = false; app.saveSettings(settings)
            app.manualCaptureState = .transcriptReady
            app.manualCaptureTranscript = "Explain database transactions and atomicity."
            app.sendManualCaptureToAI()
            try await waitUntil("temporary manual answer") { app.manualCaptureState == .suggestionReady }
            let oldID = try #require(app.currentSession?.id)
            app.retryManualCapture()
            settings.saveTranscriptsLocally = true; app.saveSettings(settings)
            app.manualCaptureState = .transcriptReady
            app.manualCaptureTranscript = "Explain database transactions and atomicity."
            app.sendManualCaptureToAI()
            try await waitUntil("new saved manual answer") { app.manualCaptureState == .suggestionReady }
            let newID = try #require(app.currentSession?.id)
            try await waitUntil("new manual row") { ((try? app.suggestionRepository.suggestions(sessionID: newID).count) ?? 0) == 1 }
            #expect(oldID != newID)
            #expect(try app.sessionRepository.session(id: oldID) == nil)
            #expect(try app.transcriptRepository.segments(sessionID: oldID).isEmpty)
            #expect(try app.sessionRepository.session(id: newID) != nil)
            #expect(try app.transcriptRepository.segments(sessionID: newID).count == 1)
            app.cancelManualCapture()
        } catch {
            await app.shutdownForTesting()
            throw error
        }
        await app.shutdownForTesting()
    }

    @Test func stopAndNewStartInvalidatePendingCaptureStartTokens() {
        let fence = CaptureStartFence()
        let pending = fence.begin()
        fence.invalidate()
        #expect(!fence.isCurrent(pending))
        let replacement = fence.begin()
        #expect(fence.isCurrent(replacement))
        #expect(!fence.isCurrent(pending))
        fence.invalidate()
        #expect(!fence.isCurrent(replacement))
    }

    @Test func oldSpeechCallbacksAndTimeoutCannotCompleteReplacementRequest() async throws {
        resetMockHooks(); defer { resetMockHooks() }
        let clock = ControlledGenerationWatchdogClock()
        let service = ManualQuestionTranscriptionService(finalizeDelayProvider: clock)
        var callbacks: [(String) -> Void] = []
        ManualQuestionTranscriptionService.mockStartTranscription = { _, final, _ in callbacks.append(final) }
        var received: [String] = []
        var requests: [Task<String, Error>] = []
        @MainActor func cancelAndJoinRequests() async {
            service.cancel()
            clock.cancelAll()
            requests.forEach { $0.cancel() }
            for request in requests { _ = await request.result }
        }
        do {
            try await service.startTranscription(onPartialResult: { _ in }, onFinalResult: { received.append($0) }, onError: { _ in })
            let oldWait = Task { try await service.endAudioAndFinalize(timeoutSeconds: 0.08) }
            requests.append(oldWait)
            try await GenerationCoordinator.withTimeout(seconds: 30) {
                try await clock.waitUntilScheduled()
            }
            #expect(clock.requestedNanoseconds == [80_000_000])
            service.cancel()
            do { _ = try await oldWait.value; Issue.record("Cancelled transcription should throw") } catch is CancellationError {} catch { Issue.record("Unexpected cancellation error") }
            #expect(clock.pendingCount == 0)
            try await service.startTranscription(onPartialResult: { _ in }, onFinalResult: { received.append($0) }, onError: { _ in })
            let newWait = Task { try await service.endAudioAndFinalize(timeoutSeconds: 1) }
            requests.append(newWait)
            try await GenerationCoordinator.withTimeout(seconds: 30) {
                try await clock.waitUntilScheduled(minimumCount: 2)
            }
            #expect(clock.requestedNanoseconds == [80_000_000, 1_000_000_000])
            // Cross the cancelled request's exact deadline after its replacement
            // registered, rather than depending on MainActor scheduling delays.
            clock.advance(by: 80_000_000)
            callbacks[0]("STALE_OLD_RECOGNIZER")
            #expect(clock.pendingCount == 1)
            #expect(received.isEmpty)
            callbacks[1]("Current request")
            #expect(try await newWait.value == "Current request")
            #expect(received == ["Current request"])
        } catch {
            await cancelAndJoinRequests()
            throw error
        }
        await cancelAndJoinRequests()
        #expect(clock.pendingCount == 0)
    }

    private struct ManualLocalProvider: LocalLLMProvider {
        let id = "manual-local-test"
        let displayName = "Manual local test"
        func healthCheck(modelName: String) async -> LocalLLMHealth { .init(ollamaRunning: true, selectedModel: modelName, modelInstalled: true, providerSource: .ollamaQwen, lastError: nil) }
        func pullModel(_ modelName: String) -> AsyncThrowingStream<ModelDownloadProgress, Error> { AsyncThrowingStream { $0.finish() } }
        func generateAnswer(request: LocalLLMRequest) async throws -> AsyncThrowingStream<LLMToken, Error> {
            try await Task.sleep(for: .milliseconds(150))
            return AsyncThrowingStream { continuation in
                continuation.yield(.init(text: "A database transaction groups operations into one atomic unit. Atomicity means all operations commit together or roll back together.", source: .ollamaQwen, modelName: request.modelName))
                continuation.finish()
            }
        }
    }

    private struct WaitTimeout: Error, CustomStringConvertible {
        let description: String
    }

    private func makeTemporaryDatabase() throws -> AppDatabase {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HirevaManualCaptureTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try AppDatabase(path: directory.appendingPathComponent("test.sqlite"))
    }

    private func setupOnboardingData(database: AppDatabase) async throws {
        let documents = DocumentRepository(database: database)
        let cv = try documents.saveDocument(
            type: .cv,
            title: "Manual Capture CV",
            content: String(repeating: "Built Swift Package tests and robotics software using Python, C++, ROS2, AI perception, Core Audio, and ScreenCaptureKit. ", count: 8)
        )
        let opportunityDocument = try documents.saveDocument(
            type: .jobDescription,
            title: "Manual Capture Role",
            content: String(repeating: "The principal Swift macOS role values automated testing, practical robotics systems, reliable audio capture, and engineering growth. ", count: 8)
        )
        let contexts = InterviewContextRepository(database: database)
        let profile = CandidateProfile(
            id: "manual-capture-profile",
            displayName: "Manual Capture Candidate",
            sourceDocumentIDs: [cv.id],
            education: [],
            experience: [evidence(
                id: "manual-capture-experience",
                statement: "Built Swift Package tests and macOS audio capture software using Core Audio and ScreenCaptureKit.",
                documentID: cv.id,
                type: .experience
            )],
            projects: [evidence(
                id: "manual-capture-project",
                statement: "Built robotics and AI perception projects using Python, C++, and ROS2 for practical robot deployment.",
                documentID: cv.id,
                type: .project
            )],
            skills: [evidence(
                id: "manual-capture-skills",
                statement: "Comfortable with Python and ROS2 and actively improving C++ for performance-critical robotics systems.",
                documentID: cv.id,
                type: .skill
            )],
            publications: [],
            achievements: [],
            declaredGaps: [],
            goals: [evidence(
                id: "manual-capture-goal",
                statement: "Wants a Swift robotics role that combines real robot deployment with engineering growth.",
                documentID: cv.id,
                type: .goal
            )],
            generatedSummary: nil,
            version: 1,
            updatedAt: Date(timeIntervalSince1970: 1)
        )
        let opportunity = OpportunityContext(
            id: "manual-capture-opportunity",
            title: "Principal Swift macOS Engineer",
            organisation: "Test Organisation",
            opportunityType: .job,
            responsibilities: [evidence(
                id: "manual-capture-responsibility",
                statement: "Build reliable audio capture and practical robotics software.",
                documentID: opportunityDocument.id,
                type: .responsibility
            )],
            requiredSkills: [evidence(
                id: "manual-capture-required-skill",
                statement: "Swift Package testing, Core Audio, ScreenCaptureKit, Python, C++, and ROS2.",
                documentID: opportunityDocument.id,
                type: .requiredSkill
            )],
            preferredSkills: [],
            researchTopics: [],
            evaluationCriteria: [],
            sourceDocumentIDs: [opportunityDocument.id],
            version: 1,
            updatedAt: Date(timeIntervalSince1970: 1)
        )
        try contexts.saveCandidateProfile(profile)
        try contexts.saveOpportunityContext(opportunity)
        try contexts.saveSelection(InterviewContextSelection(
            candidateProfileID: profile.id,
            opportunityContextID: opportunity.id,
            domainProfileID: .softwareEngineering
        ))
        try contexts.saveConfigurationOrigin(.automaticDocuments)
    }

    private func evidence(
        id: String,
        statement: String,
        documentID: String,
        type: EvidenceType
    ) -> ProfileEvidence {
        ProfileEvidence(
            id: id,
            statement: statement,
            sourceDocumentID: documentID,
            sourceChunkID: "\(id)-chunk",
            sourceSpan: statement,
            confidence: 1,
            evidenceType: type,
            explicitness: .explicit
        )
    }

    private final class MockPermissionService: PermissionService {
        var micRequestedCount = 0
        var speechRequestedCount = 0

        override func checkMicrophonePermission() -> MicrophonePermissionState {
            return .authorized
        }

        override func requestMicrophonePermission() async -> MicrophonePermissionState {
            micRequestedCount += 1
            return .authorized
        }

        override func requestSpeechRecognition() async -> PermissionState {
            speechRequestedCount += 1
            return .granted
        }

        override func speechStatus() -> PermissionState {
            return .granted
        }

        override func snapshot() -> PermissionSnapshot {
            return PermissionSnapshot(
                microphone: .granted,
                speechRecognition: .granted,
                screenRecording: .granted,
                systemAudioCapture: .granted
            )
        }

        override func refreshPermissions() -> PermissionSnapshot {
            return snapshot()
        }
    }

    private func makeAppState(
        database: AppDatabase,
        client: any LLMClientProtocol,
        permissionService: MockPermissionService
    ) throws -> AppState {
        let settings = SettingsRepository(database: database)
        try settings.ensureDefaultProviderConfigurations()
        if let deepSeek = try settings.providerConfigurations().first(where: { $0.kind == .deepSeek }) {
            try settings.setActiveRealtimeProvider(id: deepSeek.id)
        }
        let router = LLMRouter(settingsRepository: settings, clients: [.deepSeek: client])
        let appState = AppState(
            database: database,
            questionRoutingProvider: HermeticQuestionRoutingProvider(),
            llmRouter: router,
            permissionService: permissionService,
            keychainService: KeychainService(store: InMemoryMockKeychainStore()),
            dialogueDefaults: nil
        )
        appState.answerProviderModeOverride = .deepSeekPrimary
        appState.automaticContextReadiness = .ready
        ManualQuestionCaptureService.mockCancelCapture = {}
        ManualQuestionTranscriptionService.mockCancel = {}
        return appState
    }

    private func waitUntil(
        _ description: String,
        timeout: Duration = .seconds(8),
        condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() {
            guard clock.now < deadline else {
                throw WaitTimeout(description: "Timed out waiting for \(description)")
            }
            try await clock.sleep(for: .milliseconds(5))
        }
    }

    final class TrackingLLMClient: LLMClientProtocol {
        let providerKind: LLMProviderKind = .deepSeek
        private struct State: Sendable {
            var chatCallsCount = 0
            var lastMessages: [LLMChatMessage] = []
        }
        private let state = OSAllocatedUnfairLock(initialState: State())
        var chatCallsCount: Int { state.withLock { $0.chatCallsCount } }
        var lastMessages: [LLMChatMessage] { state.withLock { $0.lastMessages } }

        func testConnection(configuration: LLMProviderConfiguration) async throws -> LLMConnectionTestResult {
            return LLMConnectionTestResult(success: true, message: "ok", latencyMS: 1, models: [])
        }

        func chatCompletion(
            configuration: LLMProviderConfiguration,
            messages: [LLMChatMessage],
            responseFormat: LLMResponseFormat?,
            options: LLMRequestOptions
        ) async throws -> LLMChatResult {
            state.withLock { state in
                state.chatCallsCount += 1
                state.lastMessages = messages
            }
            let prompt = messages.last?.content ?? ""
            let question = prompt.components(separatedBy: "CURRENT QUESTION TO ANSWER:\n").last?.components(separatedBy: "\n").first ?? ""
            let answer = question.localizedCaseInsensitiveContains("comfortable")
                ? "I am comfortable with Python and ROS2 and actively improving C++."
                : "Swift Package tests exercise public functions with known inputs and expected outputs. Run swift test, cover failure paths, and keep audio capture dependencies isolated for repeatable tests."
            let content = """
            {
                "strategy": "Technical Deep Dive",
                "say_first": "\(answer)",
                "key_points": ["Explain the relevant tools and verification boundaries."],
                "follow_up_ready": ["I can explain each tool's role and how to test the workflow."],
                "confidence": 0.95,
                "caution": "None"
            }
            """
            return LLMChatResult(
                content: content,
                modelName: configuration.model,
                providerKind: configuration.kind,
                providerName: configuration.name,
                baseURL: configuration.baseURL,
                latencyMS: 100,
                isLocal: false,
                rawResponse: nil
            )
        }

        func listModels(configuration: LLMProviderConfiguration) async throws -> [LLMModelInfo] {
            return []
        }
    }

    // Reset all mock hooks before/after tests
    private func resetMockHooks() {
        ScreenSystemAudioPermissionProbe.mockProbe = nil
        ManualQuestionCaptureService.mockStartCapture = nil
        ManualQuestionCaptureService.mockStopCapture = nil
        ManualQuestionCaptureService.mockCancelCapture = nil
        ManualQuestionTranscriptionService.mockStartTranscription = nil
        ManualQuestionTranscriptionService.mockEndAudioAndFinalize = nil
        ManualQuestionTranscriptionService.mockCancel = nil
    }

    // Helper to create a dummy PCM audio buffer
    private func makeDummyAudioBuffer() -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100.0, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
        buffer.frameLength = 1024
        return buffer
    }

    // MARK: - Requirement 1 & 4 Tests
    @Test
    func testSystemAudioManualCapturePermissionsAndSpeakerMapping() async throws {
        resetMockHooks()
        defer { resetMockHooks() }

        let database = try makeTemporaryDatabase()
        try await setupOnboardingData(database: database)

        let mockPermission = MockPermissionService()
        let trackingLLM = TrackingLLMClient()
        let appState = try makeAppState(database: database, client: trackingLLM, permissionService: mockPermission)
        do {

            // 1. Force systemAudio manual capture source
            var settings = appState.settings
            settings.manualCaptureSource = .systemAudio
            settings.showTranscriptBeforeSending = false
            settings.autoSendAfterTranscription = true
            appState.saveSettings(settings)

            // Mock preflight screen recording to succeed
            ScreenSystemAudioPermissionProbe.mockProbe = {
                return ScreenSystemAudioPermissionProbeResult(
                    preflightGranted: true,
                    shareableContentProbeSucceeded: true,
                    streamAudioProbeSucceeded: true,
                    errorDescription: nil,
                    likelyIdentityMismatch: false
                )
            }

            // Mock audio capture start
            var captureStarted = false
            ManualQuestionCaptureService.mockStartCapture = { source, maxSecs, timeoutBlock in
                captureStarted = true
                #expect(source == .systemAudio)
            }

            // Mock transcription start
            var transcriptionStarted = false
            ManualQuestionTranscriptionService.mockStartTranscription = { onPartial, onFinal, onError in
                transcriptionStarted = true
            }

            // Create an active session so database persistence triggers
            let session = try appState.createContextBoundSession(mode: .microphone)
            appState.currentSession = session

            // Act
            appState.startManualCapture()
            try await waitUntil("system-audio manual recording to start") {
                appState.manualCaptureState == .recording && captureStarted && transcriptionStarted
            }

            // System capture does not request microphone access. Its Apple Speech
            // transcription adapter still requires Speech Recognition permission.
            #expect(mockPermission.micRequestedCount == 0)
            #expect(mockPermission.speechRequestedCount == 1)
            #expect(captureStarted)
            #expect(transcriptionStarted)
            #expect(appState.manualCaptureState == .recording)

            // Mock stopping and transcribing
            ManualQuestionCaptureService.mockStopCapture = {
                return [self.makeDummyAudioBuffer()]
            }
            ManualQuestionTranscriptionService.mockEndAudioAndFinalize = { timeout in
                return "How comfortable are you with Python, C++, and ROS2?"
            }

            appState.stopAndTranscribeManualCapture()
            try await waitUntil("manual suggestion and transcript persistence") {
                appState.manualCaptureState == .suggestionReady && appState.transcriptSegments.last != nil
            }

            // Selecting a source is not evidence of speaker identity.
            let lastSegment = try #require(appState.transcriptSegments.last)
            #expect(lastSegment.source == .systemAudio)
            #expect(lastSegment.speaker == .unknown)
            #expect(lastSegment.text == "How comfortable are you with Python, C++, and ROS2?")

            // Validate final state is suggestionReady
            #expect(appState.manualCaptureState == .suggestionReady)
            let suggestion = try #require(appState.manualCaptureSuggestion)
            #expect(suggestion.strategy == "Technical Deep Dive")
        } catch {
            await appState.shutdownForTesting()
            throw error
        }
        await appState.shutdownForTesting()
    }

    // MARK: - Requirement 2 Test
    @Test
    func testMicrophoneManualCapturePermissions() async throws {
        resetMockHooks()
        defer { resetMockHooks() }

        let database = try makeTemporaryDatabase()
        try await setupOnboardingData(database: database)

        let mockPermission = MockPermissionService()
        let trackingLLM = TrackingLLMClient()
        let appState = try makeAppState(database: database, client: trackingLLM, permissionService: mockPermission)
        do {

            // 1. Force microphone manual capture source
            var settings = appState.settings
            settings.manualCaptureSource = .microphone
            appState.saveSettings(settings)

            // Mock audio capture start
            var captureStarted = false
            var transcriptionStarted = false
            ManualQuestionCaptureService.mockStartCapture = { source, maxSecs, timeoutBlock in
                #expect(source == .microphone)
                captureStarted = true
            }
            ManualQuestionCaptureService.mockCancelCapture = {}
            ManualQuestionTranscriptionService.mockStartTranscription = { _, _, _ in
                transcriptionStarted = true
            }
            ManualQuestionTranscriptionService.mockCancel = {}

            // Act
            appState.startManualCapture()
            try await waitUntil("microphone manual recording to start") {
                appState.manualCaptureState == .recording && captureStarted && transcriptionStarted
            }

            // Assert Constraint 2: microphone manual capture requests microphone/speech permissions
            #expect(mockPermission.micRequestedCount == 1)
            #expect(mockPermission.speechRequestedCount == 1)
            #expect(appState.manualCaptureState == .recording)
            #expect(captureStarted)
            #expect(transcriptionStarted)
        } catch {
            await appState.shutdownForTesting()
            throw error
        }
        await appState.shutdownForTesting()
    }

    // MARK: - Requirement 3 Test
    @Test
    func testShowTranscriptBeforeSendingOverridesAutoSend() async throws {
        resetMockHooks()
        defer { resetMockHooks() }

        let database = try makeTemporaryDatabase()
        try await setupOnboardingData(database: database)

        let mockPermission = MockPermissionService()
        let trackingLLM = TrackingLLMClient()
        let appState = try makeAppState(database: database, client: trackingLLM, permissionService: mockPermission)
        do {

            // Force both parameters to true
            var settings = appState.settings
            settings.manualCaptureSource = .systemAudio
            settings.showTranscriptBeforeSending = true
            settings.autoSendAfterTranscription = true
            appState.saveSettings(settings)

            // Mock preflight screen recording to succeed
            ScreenSystemAudioPermissionProbe.mockProbe = {
                return ScreenSystemAudioPermissionProbeResult(
                    preflightGranted: true,
                    shareableContentProbeSucceeded: true,
                    streamAudioProbeSucceeded: true,
                    errorDescription: nil,
                    likelyIdentityMismatch: false
                )
            }
            ManualQuestionCaptureService.mockStartCapture = { _, _, _ in }
            ManualQuestionTranscriptionService.mockStartTranscription = { _, _, _ in }

            appState.startManualCapture()
            try await waitUntil("review-mode manual recording to start") {
                appState.manualCaptureState == .recording
            }

            // Stop capture
            ManualQuestionCaptureService.mockStopCapture = { return [] }
            ManualQuestionTranscriptionService.mockEndAudioAndFinalize = { _ in
                return "A question to review"
            }

            appState.stopAndTranscribeManualCapture()
            try await waitUntil("manual transcript review state") {
                appState.manualCaptureState == .transcriptReady
            }

            // Assert Constraint 3: showTranscriptBeforeSending overrides autoSendAfterTranscription
            // State should be .transcriptReady and NOT auto-sent to AI (calls count should be 0)
            #expect(appState.manualCaptureState == .transcriptReady)
            #expect(appState.manualCaptureTranscript == "A question to review")
            #expect(trackingLLM.chatCallsCount == 0)
        } catch {
            await appState.shutdownForTesting()
            throw error
        }
        await appState.shutdownForTesting()
    }

    // MARK: - Requirement 5 Test
    @Test
    func testManualCapturedQuestionBypassesQuestionDetection() async throws {
        resetMockHooks()
        defer { resetMockHooks() }

        let database = try makeTemporaryDatabase()
        try await setupOnboardingData(database: database)

        let mockPermission = MockPermissionService()
        let trackingLLM = TrackingLLMClient()
        let appState = try makeAppState(database: database, client: trackingLLM, permissionService: mockPermission)
        do {

            var settings = appState.settings
            settings.manualCaptureSource = .systemAudio
            settings.showTranscriptBeforeSending = false
            settings.autoSendAfterTranscription = true
            appState.saveSettings(settings)

            ScreenSystemAudioPermissionProbe.mockProbe = {
                return ScreenSystemAudioPermissionProbeResult(
                    preflightGranted: true,
                    shareableContentProbeSucceeded: true,
                    streamAudioProbeSucceeded: true,
                    errorDescription: nil,
                    likelyIdentityMismatch: false
                )
            }
            ManualQuestionCaptureService.mockStartCapture = { _, _, _ in }
            ManualQuestionTranscriptionService.mockStartTranscription = { _, _, _ in }

            appState.startManualCapture()
            try await waitUntil("direct-generation manual recording to start") {
                appState.manualCaptureState == .recording
            }

            ManualQuestionCaptureService.mockStopCapture = { return [] }
            ManualQuestionTranscriptionService.mockEndAudioAndFinalize = { _ in
                return "Can we write swift package tests?"
            }

            appState.stopAndTranscribeManualCapture()
            try await waitUntil("manual generation to finish") {
                appState.manualCaptureState == .suggestionReady
            }

            // Assert Constraint 5: Bypasses QuestionDetectionService and goes directly to SuggestionGenerationService.
            // There should be exactly 1 call to LLM (the suggestion prompt), and the system prompt must NOT contain
            // question detection rules.
            #expect(trackingLLM.chatCallsCount == 1)
            let lastMsg = try #require(trackingLLM.lastMessages.first?.content)
            #expect(lastMsg.contains("expert interviewer") || lastMsg.contains("Direct Answer") || lastMsg.contains("suggest"))
            #expect(!lastMsg.contains("determine if the interviewer is asking a complete question"))
        } catch {
            await appState.shutdownForTesting()
            throw error
        }
        await appState.shutdownForTesting()
    }

    // MARK: - Requirement 6 Test
    @Test
    func testEmptyTranscriptShowsCleanErrorState() async throws {
        resetMockHooks()
        defer { resetMockHooks() }

        let database = try makeTemporaryDatabase()
        try await setupOnboardingData(database: database)

        let mockPermission = MockPermissionService()
        let trackingLLM = TrackingLLMClient()
        let appState = try makeAppState(database: database, client: trackingLLM, permissionService: mockPermission)
        do {

            var settings = appState.settings
            settings.manualCaptureSource = .systemAudio
            settings.showTranscriptBeforeSending = false
            settings.autoSendAfterTranscription = true
            appState.saveSettings(settings)

            ScreenSystemAudioPermissionProbe.mockProbe = {
                return ScreenSystemAudioPermissionProbeResult(
                    preflightGranted: true,
                    shareableContentProbeSucceeded: true,
                    streamAudioProbeSucceeded: true,
                    errorDescription: nil,
                    likelyIdentityMismatch: false
                )
            }
            ManualQuestionCaptureService.mockStartCapture = { _, _, _ in }
            ManualQuestionTranscriptionService.mockStartTranscription = { _, _, _ in }

            appState.startManualCapture()
            try await waitUntil("empty-transcript manual recording to start") {
                appState.manualCaptureState == .recording
            }

            ManualQuestionCaptureService.mockStopCapture = { return [] }
            // Return empty string as transcript result
            ManualQuestionTranscriptionService.mockEndAudioAndFinalize = { _ in
                return "   "
            }

            appState.stopAndTranscribeManualCapture()
            try await waitUntil("empty transcript error") {
                if case .error = appState.manualCaptureState { return true }
                return false
            }

            // Assert Constraint 6: Empty transcript results show a clean error state
            if case .error(let message) = appState.manualCaptureState {
                #expect(message.contains("No speech detected"))
            } else {
                #expect(Bool(false), "Expected manualCaptureState to be .error but was \(appState.manualCaptureState)")
            }
        } catch {
            await appState.shutdownForTesting()
            throw error
        }
        await appState.shutdownForTesting()
    }

    // MARK: - Requirement 7 Test
    @Test
    func testMaxDurationReachedTriggersAutomaticStop() async throws {
        resetMockHooks()
        defer { resetMockHooks() }

        let database = try makeTemporaryDatabase()
        try await setupOnboardingData(database: database)

        let mockPermission = MockPermissionService()
        let trackingLLM = TrackingLLMClient()
        let appState = try makeAppState(database: database, client: trackingLLM, permissionService: mockPermission)
        do {

            var settings = appState.settings
            settings.manualCaptureSource = .systemAudio
            settings.maxManualCaptureSeconds = 2
            settings.showTranscriptBeforeSending = false
            settings.autoSendAfterTranscription = true
            appState.saveSettings(settings)

            ScreenSystemAudioPermissionProbe.mockProbe = {
                return ScreenSystemAudioPermissionProbeResult(
                    preflightGranted: true,
                    shareableContentProbeSucceeded: true,
                    streamAudioProbeSucceeded: true,
                    errorDescription: nil,
                    likelyIdentityMismatch: false
                )
            }

            var capturedTimeoutBlock: (() -> Void)?
            ManualQuestionCaptureService.mockStartCapture = { source, maxSec, onTimeout in
                capturedTimeoutBlock = onTimeout
            }
            ManualQuestionTranscriptionService.mockStartTranscription = { _, _, _ in }

            appState.startManualCapture()
            try await waitUntil("manual timeout callback installation") {
                appState.manualCaptureState == .recording && capturedTimeoutBlock != nil
            }

            #expect(appState.manualCaptureState == .recording)
            let timeoutBlock = try #require(capturedTimeoutBlock)

            // Mock stopping and returning buffers
            ManualQuestionCaptureService.mockStopCapture = { return [] }
            ManualQuestionTranscriptionService.mockEndAudioAndFinalize = { _ in
                return "How do you test Swift packages?"
            }

            // Trigger timeout block manually
            timeoutBlock()
            try await waitUntil("max-duration manual generation to finish") {
                appState.manualCaptureState == .suggestionReady
            }

            // Assert Constraint 7: Max duration reached triggers automatic stop
            // The AppState should have handled the timeout, finalized, and turned state to suggestionReady or error
            #expect(appState.manualCaptureState == .suggestionReady)
            #expect(appState.manualCaptureTranscript == "How do you test Swift packages?")
        } catch {
            await appState.shutdownForTesting()
            throw error
        }
        await appState.shutdownForTesting()
    }

    @Test
    func testManualCaptureBufferDiagnosticsRemainNonzero() async throws {
        resetMockHooks()
        defer { resetMockHooks() }

        let database = try makeTemporaryDatabase()
        try await setupOnboardingData(database: database)

        let mockPermission = MockPermissionService()
        let trackingLLM = TrackingLLMClient()
        let appState = try makeAppState(database: database, client: trackingLLM, permissionService: mockPermission)
        do {

            let captureService = ManualQuestionCaptureService.shared
            let originalBufferCount = captureService.capturedBufferCount
            let originalDuration = captureService.recordingDuration
            let originalTimestamp = captureService.lastBufferTimestamp
            defer {
                captureService.capturedBufferCount = originalBufferCount
                captureService.recordingDuration = originalDuration
                captureService.lastBufferTimestamp = originalTimestamp
            }

            ManualQuestionTranscriptionService.mockStartTranscription = { _, _, _ in }
            ManualQuestionCaptureService.mockStartCapture = { _, _, _ in }
            appState.startManualCapture()
            let startup = try #require(appState.manualCaptureController.startupTask)
            await startup.value
            #expect(appState.manualCaptureState == .recording)
            captureService.capturedBufferCount = 42
            captureService.recordingDuration = 10.5
            let testTimestamp = Date()
            captureService.lastBufferTimestamp = testTimestamp

            // Stop capture
            ManualQuestionCaptureService.mockStopCapture = { return [] }
            ManualQuestionTranscriptionService.mockEndAudioAndFinalize = { _ in return "What do you offer?" }

            appState.stopAndTranscribeManualCapture()
            try await waitUntil("manual buffer diagnostics transcription") {
                appState.manualCaptureTranscript == "What do you offer?"
            }

            #expect(appState.manualCaptureBufferCount == 42)
            #expect(abs(appState.manualCaptureDuration - 10.5) <= 0.30)
            #expect(appState.manualCaptureTranscript == "What do you offer?")
        } catch {
            await appState.shutdownForTesting()
            throw error
        }
        await appState.shutdownForTesting()
    }

    @Test
    func testLLMFailureKillsNotState() async throws {
        resetMockHooks()
        defer { resetMockHooks() }

        let database = try makeTemporaryDatabase()
        try await setupOnboardingData(database: database)

        final class FailingLLMClient: LLMClientProtocol {
            let providerKind: LLMProviderKind = .deepSeek
            func testConnection(configuration: LLMProviderConfiguration) async throws -> LLMConnectionTestResult {
                return LLMConnectionTestResult(success: false, message: "fail", latencyMS: 1, models: [])
            }
            func chatCompletion(configuration: LLMProviderConfiguration, messages: [LLMChatMessage], responseFormat: LLMResponseFormat?, options: LLMRequestOptions) async throws -> LLMChatResult {
                throw NSError(domain: "test", code: -1, userInfo: [NSLocalizedDescriptionKey: "API provider timeout error domain"])
            }
            func listModels(configuration: LLMProviderConfiguration) async throws -> [LLMModelInfo] {
                return []
            }
        }

        let mockPermission = MockPermissionService()
        let failingLLM = FailingLLMClient()
        let appState = try makeAppState(database: database, client: failingLLM, permissionService: mockPermission)
        var reviewSettings = appState.settings
        reviewSettings.showTranscriptBeforeSending = true
        appState.saveSettings(reviewSettings)
        do {

            let recorder = ManualQuestionCaptureService.shared
            let previousCount = recorder.capturedBufferCount
            defer { recorder.capturedBufferCount = previousCount }
            ManualQuestionTranscriptionService.mockStartTranscription = { _, _, _ in }
            ManualQuestionCaptureService.mockStartCapture = { _, _, _ in }
            ManualQuestionCaptureService.mockStopCapture = { [] }
            ManualQuestionTranscriptionService.mockEndAudioAndFinalize = { _ in "What do you offer" }
            appState.startManualCapture()
            let startup = try #require(appState.manualCaptureController.startupTask)
            await startup.value
            #expect(appState.manualCaptureState == .recording)
            recorder.capturedBufferCount = 15
            appState.stopAndTranscribeManualCapture()
            let finalizer = try #require(appState.manualCaptureController.finalizationTask)
            await finalizer.value
            #expect(appState.manualCaptureState == .transcriptReady)

            appState.sendManualCaptureToAI()
            try await waitUntil("manual provider failure") {
                if case .suggestionError = appState.manualCaptureState { return true }
                return false
            }

            // Verify state is suggestionError, and transcript is retained!
            if case .suggestionError(let msg) = appState.manualCaptureState {
                #expect(msg.contains("API provider timeout error domain"))
            } else {
                Issue.record("Expected state to be suggestionError but was \(appState.manualCaptureState)")
            }
            #expect(appState.manualCaptureTranscript == "What do you offer")
            #expect(appState.manualCaptureBufferCount == 15)
        } catch {
            await appState.shutdownForTesting()
            throw error
        }
        await appState.shutdownForTesting()
    }

    @Test
    func testRetryLLMReusesTranscript() async throws {
        resetMockHooks()
        defer { resetMockHooks() }

        let database = try makeTemporaryDatabase()
        try await setupOnboardingData(database: database)

        let mockPermission = MockPermissionService()
        let trackingLLM = TrackingLLMClient()
        let appState = try makeAppState(database: database, client: trackingLLM, permissionService: mockPermission)
        var reviewSettings = appState.settings
        reviewSettings.showTranscriptBeforeSending = true
        appState.saveSettings(reviewSettings)
        do {

            let recorder = ManualQuestionCaptureService.shared
            let previousCount = recorder.capturedBufferCount
            defer { recorder.capturedBufferCount = previousCount }
            ManualQuestionTranscriptionService.mockStartTranscription = { _, _, _ in }
            ManualQuestionCaptureService.mockStartCapture = { _, _, _ in }
            ManualQuestionCaptureService.mockStopCapture = { [] }
            ManualQuestionTranscriptionService.mockEndAudioAndFinalize = { _ in
                "How comfortable are you with Python, C++, and ROS2?"
            }
            appState.startManualCapture()
            let startup = try #require(appState.manualCaptureController.startupTask)
            await startup.value
            #expect(appState.manualCaptureState == .recording)
            recorder.capturedBufferCount = 12
            appState.stopAndTranscribeManualCapture()
            let finalizer = try #require(appState.manualCaptureController.finalizationTask)
            await finalizer.value
            #expect(appState.manualCaptureState == .transcriptReady)
            appState.manualCaptureState = .suggestionError("Previous failure")

            appState.sendManualCaptureToAI()
            try await waitUntil("manual retry generation") {
                appState.manualCaptureState == .suggestionReady
            }

            #expect(appState.manualCaptureState == .suggestionReady)
            #expect(appState.manualCaptureTranscript == "How comfortable are you with Python, C++, and ROS2?")
            #expect(appState.manualCaptureSuggestion != nil)
        } catch {
            await appState.shutdownForTesting()
            throw error
        }
        await appState.shutdownForTesting()
    }

    @Test
    func testMalformedJSONRepair() async throws {
        resetMockHooks()
        defer { resetMockHooks() }

        let database = try makeTemporaryDatabase()
        try await setupOnboardingData(database: database)

        final class MalformedJSONLLMClient: LLMClientProtocol {
            let providerKind: LLMProviderKind = .deepSeek
            func testConnection(configuration: LLMProviderConfiguration) async throws -> LLMConnectionTestResult {
                return LLMConnectionTestResult(success: true, message: "ok", latencyMS: 1, models: [])
            }
            func chatCompletion(configuration: LLMProviderConfiguration, messages: [LLMChatMessage], responseFormat: LLMResponseFormat?, options: LLMRequestOptions) async throws -> LLMChatResult {
                let rawContent = """
                ```json
                {
                    "strategy": "Direct Answer",
                    "say_first": "I want this role because it connects with my robotics, AI, and perception experience, real robot deployment interests, and engineering growth.",
                    "key_points": ["Role connects with robotics and AI", "Real-world deployment and engineering growth"],
                    "follow_up_ready": [],
                    "confidence": 0.85,
                    "caution": "None",
                    "evidence_used": [],
                    "risk_level": "low",
                }
                ```
                """
                return LLMChatResult(
                    content: rawContent,
                    modelName: "test-model",
                    providerKind: .deepSeek,
                    providerName: "DeepSeek",
                    baseURL: "https://api.deepseek.com",
                    latencyMS: 100,
                    isLocal: true,
                    rawResponse: nil
                )
            }
            func listModels(configuration: LLMProviderConfiguration) async throws -> [LLMModelInfo] {
                return []
            }
        }

        let mockPermission = MockPermissionService()
        let malformedLLM = MalformedJSONLLMClient()
        let appState = try makeAppState(database: database, client: malformedLLM, permissionService: mockPermission)
        do {

            appState.manualCaptureState = .transcriptReady
            appState.manualCaptureTranscript = "Why do you want to join our team?"

            appState.sendManualCaptureToAI()
            try await waitUntil("malformed JSON repair") {
                appState.manualCaptureState == .suggestionReady
            }

            #expect(appState.manualCaptureState == .suggestionReady)
            let suggestion = try #require(appState.manualCaptureSuggestion)
            #expect(suggestion.strategy == "Direct Answer")
            #expect(suggestion.sayFirst == "I want this role because it connects with my robotics, AI, and perception experience, real robot deployment interests, and engineering growth.")
            #expect(suggestion.keyPoints.count == 2)
        } catch {
            await appState.shutdownForTesting()
            throw error
        }
        await appState.shutdownForTesting()
    }

    @Test
    func testRawTextFallbackSuggestion() async throws {
        resetMockHooks()
        defer { resetMockHooks() }

        let database = try makeTemporaryDatabase()
        try await setupOnboardingData(database: database)

        final class PlainTextLLMClient: LLMClientProtocol {
            let providerKind: LLMProviderKind = .deepSeek
            func testConnection(configuration: LLMProviderConfiguration) async throws -> LLMConnectionTestResult {
                return LLMConnectionTestResult(success: true, message: "ok", latencyMS: 1, models: [])
            }
            func chatCompletion(configuration: LLMProviderConfiguration, messages: [LLMChatMessage], responseFormat: LLMResponseFormat?, options: LLMRequestOptions) async throws -> LLMChatResult {
                let rawContent = "I want this role because it connects with my robotics, AI, and perception experience and my interest in real robot deployment.\n- Engineering growth\n- Contribute to practical robotics systems"
                return LLMChatResult(
                    content: rawContent,
                    modelName: "test-model",
                    providerKind: .deepSeek,
                    providerName: "DeepSeek",
                    baseURL: "https://api.deepseek.com",
                    latencyMS: 100,
                    isLocal: true,
                    rawResponse: nil
                )
            }
            func listModels(configuration: LLMProviderConfiguration) async throws -> [LLMModelInfo] {
                return []
            }
        }

        let mockPermission = MockPermissionService()
        let plainLLM = PlainTextLLMClient()
        let appState = try makeAppState(database: database, client: plainLLM, permissionService: mockPermission)
        do {

            appState.manualCaptureState = .transcriptReady
            appState.manualCaptureTranscript = "Why do you want to join our team?"

            appState.sendManualCaptureToAI()
            try await waitUntil("plain-text suggestion conversion") {
                appState.manualCaptureState == .suggestionReady
            }

            #expect(appState.manualCaptureState == .suggestionReady)
            let suggestion = try #require(appState.manualCaptureSuggestion)
            #expect(suggestion.strategy == "Direct Answer")
            #expect(suggestion.sayFirst.contains("I want this role"))
            #expect(suggestion.keyPoints.count >= 2)
            #expect(suggestion.keyPoints.contains("Engineering growth"))
        } catch {
            await appState.shutdownForTesting()
            throw error
        }
        await appState.shutdownForTesting()
    }
}

// These incoming failure scenarios exercise the retained Manual owner, not
// the replaced AppState runtime slots or a second finalization coordinator.
private enum MergedManualFailureScenario: CaseIterable, Equatable, Sendable {
    case audioStart, speechStart, speechDenied, probeDenied, speechDuringAudioStart, audioAfterStart
}

@Suite(.serialized)
@MainActor
private struct MergedManualCaptureFailureTests {
    @Test(.timeLimit(.minutes(1)), arguments: MergedManualFailureScenario.allCases)
    func startupAndRuntimeFailuresReleaseOwnedManualWork(scenario: MergedManualFailureScenario) async throws {
        let fixture = MergedManualCaptureFailureFixture(scenario: scenario)
        let errors = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let observation = fixture.controller.stateUpdates.sink { state in
            if case .error = state { errors.continuation.yield(()) }
        }
        defer { observation.cancel(); errors.continuation.finish(); fixture.audioEntered.continuation.finish() }
        do {
            fixture.controller.start(configuration: .init(
                source: scenario == .speechDenied || scenario == .probeDenied ? .systemAudio : .microphone,
                maxDuration: 10, showTranscriptBeforeSending: true, autoSendAfterTranscription: false))
            let startup = try #require(fixture.controller.startupTask)
            if scenario == .speechDuringAudioStart {
                _ = try await TestEventWaitTrace(label: "merged-manual.audio-start")
                    .nextEvent(in: fixture.audioEntered.stream, event: "audio-start-entered")
                let failSpeech = try #require(fixture.speechFailure)
                failSpeech("Synthetic recognition failure during audio startup")
            } else {
                await startup.value
                if scenario == .audioAfterStart {
                    #expect(fixture.controller.state == .recording)
                    let failAudio = try #require(fixture.audioFailure)
                    failAudio(MergedManualCaptureFailureFixture.Failure.injected)
                }
            }
            _ = try await TestEventWaitTrace(label: "merged-manual.failed")
                .nextEvent(in: errors.stream, event: "owner-error")
            #expect(fixture.controller.error != nil)
            #expect(fixture.controller.state != .recording)
            #expect(fixture.readyCount == 0)
            #expect(fixture.controller.transcript.isEmpty)
            switch scenario {
            case .speechDenied, .probeDenied:
                #expect(fixture.speechStarts == 0)
                #expect(fixture.audioStarts == 0)
            case .speechStart:
                #expect(fixture.speechStarts == 1)
                #expect(fixture.audioStarts == 0)
            default:
                #expect(fixture.speechStarts == 1)
                #expect(fixture.audioStarts == 1)
            }
            await fixture.startGate.release()
            await startup.value
            try await fixture.shutdown()
            #expect(fixture.speechCancels > 0)
            #expect(fixture.audioCancels > 0)
            #expect(fixture.controller.pendingTaskCount == 0)
            #expect(!fixture.controller.hasUnreleasedResources)
        } catch {
            await fixture.startGate.release()
            try? await fixture.shutdown()
            throw error
        }
    }
    @Test(.timeLimit(.minutes(1)))
    func lateCancelledStartupFailureCannotOverwriteReplacementCapture() async throws {
        let fixture = MergedManualCaptureFailureFixture(
            scenario: .speechDuringAudioStart, failFirstAudioAfterRelease: true)
        defer { fixture.audioEntered.continuation.finish() }
        let configuration = ManualCaptureController.Configuration(
            source: .microphone, maxDuration: 10,
            showTranscriptBeforeSending: true, autoSendAfterTranscription: false)
        do {
            fixture.controller.start(configuration: configuration)
            let originalStartup = try #require(fixture.controller.startupTask)
            _ = try await TestEventWaitTrace(label: "merged-manual.cancelled-audio-start")
                .nextEvent(in: fixture.audioEntered.stream, event: "original-start-entered")
            let oldSpeechFailure = try #require(fixture.speechFailure)
            let oldAudioFailure = try #require(fixture.audioFailure)

            fixture.controller.start(configuration: configuration)
            let replacementStartup = try #require(fixture.controller.startupTask)
            #expect(fixture.controller.state == .waitingForPermission)
            #expect(fixture.audioStarts == 1)
            oldSpeechFailure("Synthetic late error from cancelled Speech startup")
            await fixture.startGate.release()
            await originalStartup.value
            await replacementStartup.value

            #expect(fixture.speechStarts == 2)
            #expect(fixture.audioStarts == 2)
            #expect(fixture.controller.state == .recording)
            #expect(fixture.controller.error == nil)
            let replacementRevision = fixture.controller.revision
            oldSpeechFailure("Synthetic old Speech callback after replacement")
            oldAudioFailure(MergedManualCaptureFailureFixture.Failure.injected)
            #expect(fixture.controller.revision == replacementRevision)
            #expect(fixture.controller.state == .recording)
            #expect(fixture.controller.error == nil)
            #expect(fixture.readyCount == 0)
            try await fixture.shutdown()
            #expect(fixture.controller.pendingTaskCount == 0)
            #expect(!fixture.controller.hasUnreleasedResources)
        } catch {
            await fixture.startGate.release()
            try? await fixture.shutdown()
            throw error
        }
    }
}

private actor MergedManualStartGate {
    private var open = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        guard !open else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        open = true
        let waiting = waiters
        waiters.removeAll()
        waiting.forEach { $0.resume() }
    }
}

@MainActor
private final class MergedManualFailurePermissions: PermissionService {
    let speechDenied: Bool
    init(speechDenied: Bool) { self.speechDenied = speechDenied; super.init() }
    override func snapshot() -> PermissionSnapshot {
        .init(microphone: .granted, speechRecognition: speechDenied ? .denied : .granted,
            screenRecording: .granted, systemAudioCapture: .granted)
    }
    override func refreshPermissions() -> PermissionSnapshot { snapshot() }
    override func checkMicrophonePermission() -> MicrophonePermissionState { .authorized }
    override func speechStatus() -> PermissionState { speechDenied ? .denied : .granted }
    override func requestMicrophonePermission() async -> MicrophonePermissionState { .authorized }
    override func requestSpeechRecognition() async -> PermissionState { speechStatus() }
}

@MainActor
private final class MergedManualCaptureFailureFixture {
    enum Failure: Error { case injected }
    let startGate = MergedManualStartGate()
    let audioEntered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let systemPermissions: SystemAudioPermissionController
    var controller: ManualCaptureController!
    var speechStarts = 0
    var audioStarts = 0
    var speechCancels = 0
    var audioCancels = 0
    var readyCount = 0
    var speechFailure: (@Sendable (String) -> Void)?
    var audioFailure: (@Sendable (Error) -> Void)?

    init(scenario: MergedManualFailureScenario, failFirstAudioAfterRelease: Bool = false) {
        let permissions = MergedManualFailurePermissions(speechDenied: scenario == .speechDenied)
        systemPermissions = SystemAudioPermissionController(permissions: permissions,
            initialSnapshot: permissions.snapshot(), probe: {
                .init(preflightGranted: scenario != .probeDenied,
                    shareableContentProbeSucceeded: scenario != .probeDenied,
                    streamAudioProbeSucceeded: scenario != .probeDenied,
                    errorDescription: nil, likelyIdentityMismatch: false)
            }, stopProbe: {})
        let audio = ManualCaptureCapabilities.Audio(start: { [weak self] _, _, onFailure, _ in
            guard let self else { throw CancellationError() }
            audioStarts += 1
            audioFailure = onFailure
            audioEntered.continuation.yield(())
            if scenario == .audioStart { throw Failure.injected }
            if scenario == .speechDuringAudioStart {
                let startingRound = audioStarts
                await startGate.wait()
                if failFirstAudioAfterRelease && startingRound == 1 { throw Failure.injected }
            }
        }, stop: { .init(buffers: [], bufferCount: 0, lastBufferTimestamp: nil, drain: nil) },
            cancel: { [weak self] in self?.audioCancels += 1; return nil },
            finishStop: { if let stop = $0 { try await stop.task.value } },
            retryStop: { try await $0.task.value }, duration: { 0 }, level: { 0 }, decibels: { -90 },
            bufferCount: { 0 }, lastBufferTimestamp: { nil },
            changes: Empty<Void, Never>().eraseToAnyPublisher())
        let speech = ManualCaptureCapabilities.Speech(start: { [weak self] _, _, onError in
            guard let self else { throw CancellationError() }
            speechStarts += 1
            speechFailure = onError
            if scenario == .speechStart { throw Failure.injected }
        }, append: { _ in }, finalize: { _ in "Unused synthetic transcript" },
            cancel: { [weak self] in self?.speechCancels += 1 })
        controller = ManualCaptureController(dependencies: .init(permissions: permissions,
            systemPermissions: systemPermissions, audio: audio, speech: speech,
            prepareLiveTeardown: { nil }, feedback: { _ in }, clearFeedback: { _ in },
            onReady: { [weak self] _, _ in self?.readyCount += 1 }))
    }

    func shutdown() async throws {
        try await controller.shutdown()
        try await systemPermissions.shutdown()
    }
}
