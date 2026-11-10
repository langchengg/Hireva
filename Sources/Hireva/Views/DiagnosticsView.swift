import AppKit
import SwiftUI

struct DiagnosticsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var diagnosticsState: DiagnosticsState
    @ObservedObject var live: LiveInterviewFeature
    @ObservedObject var localModels: LocalModelsSetupViewModel
    @ObservedObject private var settingsState: SettingsState
    @State private var mockQuestion = ""
    @State private var parakeetRuntimeDiagnostics = ParakeetRuntimeDiagnostics.unavailable()

    init(appState: AppState) {
        self.appState = appState
        diagnosticsState = appState.diagnosticsState
        live = appState.liveInterview
        localModels = appState.localModelsSetupState
        settingsState = appState.settingsState
    }

    var body: some View {
        TabView {
            diagnosticsPage(title: "Build") {
                BuildIdentityCardView(identity: appState.buildIdentity)
            }
            .tabItem { Label("Build", systemImage: "shippingbox") }

            diagnosticsPage(title: "Provider") {
                providerTab
            }
            .tabItem { Label("Provider", systemImage: "server.rack") }

            diagnosticsPage(title: "Local Models") {
                localModelsTab
            }
            .tabItem { Label("Local", systemImage: "square.stack.3d.up") }

            diagnosticsPage(title: "Current Generation") {
                currentGenerationTab
                DisclosureGroup("Synthetic Transcript Injection (diagnostic only)") {
                    Text("This tests detection and generation without audio. It is not a Practice attempt. Stop real capture first; synthetic text uses a separate mock session.").font(.caption)
                    Picker("Synthetic speaker", selection: $appState.selectedMockSpeaker) {
                        Text("Interviewer").tag(SpeakerRole.interviewer)
                        Text("Candidate").tag(SpeakerRole.candidate)
                        Text("Unknown").tag(SpeakerRole.unknown)
                    }
                    TextField("Synthetic transcript", text: $mockQuestion, axis: .vertical)
                    Button("Inject Synthetic Transcript") { appState.submitMockQuestion(mockQuestion); mockQuestion = "" }
                        .disabled(mockQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (appState.primaryHomeActionShouldStop && appState.currentSession?.mode != .mock))
                }
            }
            .tabItem { Label("Generation", systemImage: "sparkles") }

            ScrollView {
                RAGDiagnosticsView(appState: appState)
                    .padding(28)
                    .frame(maxWidth: 960, alignment: .leading)
            }
            .tabItem { Label("RAG", systemImage: "doc.text.magnifyingglass") }

            diagnosticsPage(title: "Audio") {
                audioTab
            }
            .tabItem { Label("Audio", systemImage: "waveform") }

            PermissionsDiagnosticView(appState: appState)
                .tabItem { Label("Permissions", systemImage: "lock.shield") }

            diagnosticsPage(title: "Capture Events") {
                captureEventsTab
            }
            .tabItem { Label("Capture Events", systemImage: "list.bullet.rectangle") }

            diagnosticsPage(title: "Latency") {
                latencyTab
            }
            .tabItem { Label("Latency", systemImage: "timer") }

            diagnosticsPage(title: "Keychain") {
                keychainTab
            }
            .tabItem { Label("Keychain", systemImage: "key.fill") }
        }
        .navigationTitle("Diagnostics")
        .task {
            await localModels.refresh(qwenModel: settingsState.selectedQwenModelName)
            guard !Task.isCancelled else { return }
            parakeetRuntimeDiagnostics = await ParakeetSidecarRuntimeClient().runtimeDiagnostics()
        }
    }

    private func diagnosticsPage<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(title)
                    .font(.largeTitle.weight(.bold))
                content()
            }
            .padding(28)
            .frame(maxWidth: 960, alignment: .leading)
        }
    }

    private var providerTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card("Active Provider", icon: "brain") {
                diagnosticRow("Realtime", settingsState.activeRealtimeProviderBadge)
                diagnosticRow("Recap", settingsState.activeRecapProvider.map { "\($0.name): \($0.model)" } ?? "None")
                diagnosticRow("Last provider", diagnosticsState.developer.lastProviderName ?? "None")
                diagnosticRow("Last model", diagnosticsState.developer.lastProviderModel ?? "None")
                diagnosticRow("Last error", diagnosticsState.developer.lastError ?? "None")
                ActionButton(
                    appState: appState,
                    actionID: ActionID.testDeepSeek,
                    title: "Test DeepSeek",
                    loadingTitle: "Testing...",
                    successTitle: "Connected",
                    systemImage: "network",
                    isProminent: true,
                    disabled: settingsState.isTestingConnection
                ) {
                    settingsState.testDeepSeekConnection()
                }
                InlineStatusBanner(appState.latestActionFeedback(for: ActionID.testDeepSeek))
                if let result = settingsState.connectionResult {
                    Text(result)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            card("AI Router Diagnostics", icon: "point.3.connected.trianglepath.dotted") {
                diagnosticRow("Last switched at", settingsState.lastProviderSwitchTimestamp.map { DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .medium) } ?? "Never")
                diagnosticRow("Last switch error", settingsState.lastProviderSwitchError ?? "None")
                diagnosticRow("Question detection provider", appState.lastQuestionDetectionProvider ?? "None")
                diagnosticRow("Question detection model", appState.lastQuestionDetectionModel ?? "None")
                diagnosticRow("Suggestion provider", appState.lastSuggestionGenerationProvider ?? "None")
                diagnosticRow("Suggestion model", appState.lastSuggestionGenerationModel ?? "None")
            }
        }
    }

    private var localModelsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card("Local Model Readiness", icon: "square.stack.3d.up") {
                diagnosticRow("Local setup page", "Setup & Local Models")
                diagnosticRow("selectedQwenModel", settingsState.selectedQwenModelName)
                diagnosticRow("ollamaRunning", localModels.qwenHealth.ollamaRunning ? "true" : "false")
                diagnosticRow("qwenModelInstalled", localModels.qwenHealth.modelInstalled ? "true" : "false")
                diagnosticRow("localQwenReady", localModels.qwenHealth.isReady ? "true" : "false")
                diagnosticRow("selectedAnswerProvider", appState.selectedAnswerProviderMode.rawValue)
                diagnosticRow("activeAnswerProvider", settingsState.activeRealtimeProviderBadge)
                diagnosticRow(
                    "activeLLMSource",
                    appState.finalVisibleSource
                        ?? appState.currentSuggestion?.finalVisibleSource
                        ?? "None"
                )
                diagnosticRow("defaultAnswerProvider", AnswerProviderMode.localQwenPrimary.rawValue)
                diagnosticRow("lastOllamaError", localModels.qwenHealth.lastError ?? "None")
                diagnosticRow("selectedASRProvider", settingsState.selectedASRProviderID.rawValue)
                diagnosticRow("activeASRProvider", appState.activeASRProviderID?.rawValue ?? "None")
                diagnosticRow("defaultASRSelection", ASRProviderID.appleSpeech.rawValue)
                diagnosticRow("asrModelStatus", localModels.transcriptionStatus.displayName)
                diagnosticRow("recommendedLocalASR", LocalModelDescriptor.defaultParakeetASR.displayName)
                diagnosticRow("parakeetModelPath", localModels.modelPath(for: .defaultParakeetASR).path)
                diagnosticRow("modelVersion", LocalModelDescriptor.defaultParakeetASR.version ?? "unversioned")
                diagnosticRow("parakeetRuntimeStatus", localModels.parakeetRuntimeStatusText)
                diagnosticRow("parakeetRuntimeReady", parakeetRuntimeDiagnostics.healthStatus == "ok" ? "true" : "false")
                diagnosticRow("runtimeMode", parakeetRuntimeDiagnostics.runtimeMode)
                diagnosticRow("helperPath", parakeetRuntimeDiagnostics.helperPath)
                diagnosticRow("helperBundled", parakeetRuntimeDiagnostics.helperBundled ? "true" : "false")
                diagnosticRow("helperExecutable", parakeetRuntimeDiagnostics.helperExecutable ? "true" : "false")
                diagnosticRow("helperArchitecture", parakeetRuntimeDiagnostics.helperArchitecture)
                diagnosticRow("runtimeVersion", parakeetRuntimeDiagnostics.runtimeVersion)
                diagnosticRow("sherpaVersion", parakeetRuntimeDiagnostics.sherpaVersion)
                diagnosticRow("onnxRuntimeVersion", parakeetRuntimeDiagnostics.onnxRuntimeVersion)
                diagnosticRow("runtimeHealthStatus", parakeetRuntimeDiagnostics.healthStatus)
                diagnosticRow("runtimeModelStatus", parakeetRuntimeDiagnostics.modelStatus)
                diagnosticRow("lastRuntimeHealthError", parakeetRuntimeDiagnostics.lastHealthError ?? "None")
                diagnosticRow("latestTranscriptASRSource", appState.latestTranscriptASRSource)
                diagnosticRow("Answer source", AnswerSource.ollamaQwen.rawValue)
                diagnosticRow("ASR sources", ASRSource.allCases.map(\.rawValue).joined(separator: ", "))
                diagnosticRow("DeepSeek source remains", AnswerSource.deepseekStream.rawValue)
                diagnosticRow("Apple Speech fallback", "default provider")
                Button {
                    appState.selectSection(.localModels)
                } label: {
                    Label("Open Setup & Local Models", systemImage: "arrow.right.circle")
                }
                .buttonStyle(.borderedProminent)
            }

            card("Source Metadata Rules", icon: "tag") {
                diagnosticRow("Provider success", AnswerSource.deepseekStream.rawValue)
                diagnosticRow("Local Qwen", AnswerSource.ollamaQwen.rawValue)
                diagnosticRow("Soft fallback", AnswerSource.ragTemplateSoftFallback.rawValue)
                diagnosticRow("Timeout fallback", AnswerSource.localTimeoutFallback.rawValue)
                diagnosticRow("Provider error", AnswerSource.providerError.rawValue)
            }
        }
    }

    private var currentGenerationTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card("Current Generation", icon: "sparkles") {
                diagnosticRow("generationState", appState.generationUIState.displayName)
                diagnosticRow("activeGenerationID", appState.activeGenerationID ?? "None")
                diagnosticRow("activeCandidateProfileId", appState.activeCandidateProfileID ?? "None")
                diagnosticRow("activeCandidateProfileVersion", appState.candidateProfiles.first(where: { $0.id == appState.activeCandidateProfileID }).map { "\($0.version)" } ?? "None")
                diagnosticRow("activeOpportunityContextId", appState.activeOpportunityContextID ?? "None")
                diagnosticRow("activeOpportunityContextVersion", appState.opportunityContexts.first(where: { $0.id == appState.activeOpportunityContextID }).map { "\($0.version)" } ?? "None")
                diagnosticRow("contextSnapshotId", appState.activeContextSnapshot?.id ?? appState.currentSession?.contextSnapshotID ?? "None")
                diagnosticRow("domainProfileId", appState.activeInterviewDomainID.rawValue)
                diagnosticRow("candidateEvidenceCount", "\(appState.contextReadiness.candidateFactCount)")
                diagnosticRow("opportunityEvidenceCount", "\(appState.contextReadiness.opportunityRequirementCount)")
                diagnosticRow("automaticContextReadiness", appState.automaticContextReadiness.rawValue)
                diagnosticRow("contextExtractionProvider", appState.automaticContextBuildResult?.metrics.usedLocalQwen == true ? "local_qwen" : "verified_local_extractor")
                diagnosticRow("profileExtractionMs", appState.automaticContextBuildResult.map { "\($0.metrics.profileExtractionMS)" } ?? "None")
                diagnosticRow("opportunityExtractionMs", appState.automaticContextBuildResult.map { "\($0.metrics.opportunityExtractionMS)" } ?? "None")
                diagnosticRow("domainInferenceMs", appState.automaticContextBuildResult.map { "\($0.metrics.domainInferenceMS)" } ?? "None")
                diagnosticRow("contextUncertainFactCount", appState.automaticContextBuildResult.map { "\($0.evidenceSummary.uncertainFactCount)" } ?? "None")
                diagnosticRow("contextConflictCount", appState.automaticContextBuildResult.map { "\($0.evidenceSummary.conflictCount)" } ?? "None")
                diagnosticRow("contextExtractionCacheHits", appState.automaticContextBuildResult.map { "\($0.metrics.extractionCacheHitCount)" } ?? "None")
                diagnosticRow("retrievedCandidateEvidenceIDs", appState.currentSuggestion?.candidateEvidenceIDs.joined(separator: ", ") ?? "None")
                diagnosticRow("retrievedOpportunityEvidenceIDs", appState.currentSuggestion?.opportunityEvidenceIDs.joined(separator: ", ") ?? "None")
                diagnosticRow("groundingDecision", appState.currentSuggestion?.groundingDecision ?? "None")
                diagnosticRow("unsupportedClaimCount", appState.currentSuggestion?.unsupportedClaimCount.map(String.init) ?? "None")
                diagnosticRow("contextIsolationStatus", appState.currentSuggestion?.contextIsolationStatus ?? "None")
                diagnosticRow("activeQuestionID", appState.activeQuestionID ?? "None")
                diagnosticRow("activeTriggerPath", appState.activeTriggerPath?.rawValue ?? "None")
                diagnosticRow("activeGenerationStartedAt", diagnosticTime(appState.activeGenerationStartedAt))
                diagnosticRow("activeGenerationElapsedMs", appState.activeGenerationElapsedMs.map { "\($0)" } ?? "None")
                diagnosticRow("lastGenerationStateChangeAt", diagnosticTime(live.lastGenerationStateChangeAt))
                diagnosticRow("activeTaskSummary", appState.activeTaskSummary)
                diagnosticRow("previousGenerationID", appState.previousGenerationID ?? "None")
                diagnosticRow("questionID", appState.currentGenerationTelemetry.questionID ?? "None")
                diagnosticRow("generationID", appState.currentGenerationTelemetry.generationID ?? "None")
                diagnosticRow("triggerPath", appState.currentGenerationTelemetry.triggerPath?.rawValue ?? "None")
                diagnosticRow("elapsedMs", appState.currentGenerationTelemetry.elapsedMs.map { "\($0)" } ?? "None")
                diagnosticRow("visibleAnswerExists", appState.visibleAnswerExists ? "true" : "false")
                diagnosticRow("currentSpinnerVisible", appState.currentSpinnerVisible ? "true" : "false")
                diagnosticRow("currentSuggestionExists", appState.currentSuggestion == nil ? "false" : "true")
                diagnosticRow("fallbackWatchdogActive", appState.fallbackWatchdogActive ? "true" : "false")
                diagnosticRow("stageBTaskActive", appState.stageBTaskActive ? "true" : "false")
                diagnosticRow("providerStreamActive", appState.providerStreamActive ? "true" : "false")
                diagnosticRow("ollamaEndpoint", appState.ollamaDiagnostics.endpoint)
                diagnosticRow("ollamaModel", appState.ollamaDiagnostics.model)
                diagnosticRow("ollamaStreamMode", appState.ollamaDiagnostics.streamMode ? "true" : "false")
                diagnosticRow("responseSchema", appState.ollamaDiagnostics.responseSchema.rawValue)
                diagnosticRow("requestMessageCount", "\(appState.ollamaDiagnostics.requestMessageCount)")
                diagnosticRow("systemPromptCharacters", "\(appState.ollamaDiagnostics.systemPromptCharacters)")
                diagnosticRow("userPromptCharacters", "\(appState.ollamaDiagnostics.userPromptCharacters)")
                diagnosticRow("chunksReceived", "\(appState.ollamaDiagnostics.chunksReceived)")
                diagnosticRow("contentChunksReceived", "\(appState.ollamaDiagnostics.contentChunksReceived)")
                diagnosticRow("malformedEvents", "\(appState.ollamaDiagnostics.malformedEvents)")
                diagnosticRow("rawContentCharacters", "\(appState.ollamaDiagnostics.rawContentCharacters)")
                diagnosticRow("parsedContentCharacters", "\(appState.ollamaDiagnostics.parsedContentCharacters)")
                diagnosticRow("reasoningCharacters", "\(appState.ollamaDiagnostics.reasoningCharacters)")
                diagnosticRow("firstContentObserved", appState.ollamaDiagnostics.firstContentObserved ? "true" : "false")
                diagnosticRow("streamCompleted", appState.ollamaDiagnostics.streamCompleted ? "true" : "false")
                diagnosticRow("sectionParserResult", appState.ollamaDiagnostics.sectionParserResult)
                diagnosticRow("alignmentDecision", appState.ollamaDiagnostics.alignmentDecision)
                diagnosticRow("cancellationReason", appState.ollamaDiagnostics.cancellationReason ?? "None")
                diagnosticRow("contextSnapshotMatched", appState.ollamaDiagnostics.contextSnapshotMatched.map { $0 ? "true" : "false" } ?? "None")
                diagnosticRow("finalErrorCategory", appState.ollamaDiagnostics.finalErrorCategory?.rawValue ?? "None")
                diagnosticRow(
                    "ollamaLifecycle",
                    appState.ollamaLifecycleEvents.isEmpty
                        ? "None"
                        : appState.ollamaLifecycleEvents.map(\.name).joined(separator: " -> ")
                )
                diagnosticRow("lastProviderError", appState.currentGenerationTelemetry.providerError ?? "None")
                diagnosticRow("lastJSONParseError", appState.currentGenerationTelemetry.jsonParseError ?? "None")
                diagnosticRow("lastDBError", appState.currentGenerationTelemetry.dbError ?? "None")
                diagnosticRow("wasStaleDiscarded", appState.currentGenerationTelemetry.wasStaleDiscarded ? "true" : "false")
                diagnosticRow("cancelledGenerationCount", "\(appState.cancelledGenerationCount)")
                diagnosticRow("staleCallbackDiscardCount", "\(appState.staleCallbackDiscardCount)")
                diagnosticRow("staleDiscardCount", "\(appState.currentGenerationTelemetry.staleDiscardCount)")
                diagnosticRow("duplicateSuppressionCount", "\(appState.duplicateSuppressionCount)")
            }

            card("Question Detection", icon: "questionmark.bubble") {
                diagnosticRow("lastDetectedQuestionText", appState.lastDetectedQuestionText.isEmpty ? "None" : appState.lastDetectedQuestionText)
                diagnosticRow("lastDetectedQuestionSource", appState.lastDetectedQuestionSource.isEmpty ? "None" : appState.lastDetectedQuestionSource)
                diagnosticRow("lastDetectedQuestionSpeaker", appState.lastDetectedQuestionSpeaker.isEmpty ? "None" : appState.lastDetectedQuestionSpeaker)
                diagnosticRow("lastQuestionConfidence", String(format: "%.2f", appState.lastQuestionConfidence))
                diagnosticRow("lastQuestionIntent", appState.lastDetectionReason.isEmpty ? "None" : appState.lastDetectionReason)
                diagnosticRow("duplicateSuppressionCount", "\(appState.duplicateSuppressionCount)")
                diagnosticRow("ignoredCandidateQuestionCount", "\(appState.ignoredCandidateQuestionCount)")
                diagnosticRow("ignoredSystemAudioAnswerLikeCount", "\(appState.ignoredSystemAudioAnswerLikeCount)")
                diagnosticRow("lastIgnoredSystemAudioReason", appState.lastIgnoredSystemAudioReason.isEmpty ? "None" : appState.lastIgnoredSystemAudioReason)
                diagnosticRow("ignoredSmallTalkCount", "\(appState.ignoredSmallTalkCount)")
                diagnosticRow("detectedQuestionsInSessionCount", "\(appState.detectedQuestionsInSessionCount)")
                diagnosticRow("currentGenerationState", appState.generationUIState.displayName)
            }

            card("Last Transcript -> Question -> Generation Trace", icon: "point.3.connected.trianglepath.dotted") {
                let trace = appState.lastTranscriptQuestionGenerationTrace
                diagnosticRow("transcriptSegmentID", trace.transcriptSegmentID.isEmpty ? "None" : trace.transcriptSegmentID)
                diagnosticRow("source", trace.source.isEmpty ? "None" : trace.source)
                diagnosticRow("asrSource", trace.asrSource.isEmpty ? "None" : trace.asrSource)
                diagnosticRow("speaker", trace.speaker.isEmpty ? "None" : trace.speaker)
                diagnosticRow("isFinal", trace.isFinal ? "true" : "false")
                diagnosticRow("textLength", "\(trace.textLength)")
                diagnosticRow("normalizedText", trace.normalizedText.isEmpty ? "None" : trace.normalizedText)
                diagnosticRow("extractedQuestionCount", "\(trace.extractedQuestionCount)")
                diagnosticRow("extractedQuestionsPreview", trace.extractedQuestionsPreview.isEmpty ? "None" : trace.extractedQuestionsPreview.joined(separator: " | "))
                diagnosticRow("questionCandidate", trace.questionCandidate ? "true" : "false")
                diagnosticRow("questionConfidence", String(format: "%.2f", trace.questionConfidence))
                diagnosticRow("questionIntent", trace.questionIntent.isEmpty ? "None" : trace.questionIntent)
                diagnosticRow("ignoredReason", trace.ignoredReason.isEmpty ? "None" : trace.ignoredReason)
                diagnosticRow("duplicateSuppressed", trace.duplicateSuppressed ? "true" : "false")
                diagnosticRow("detectedQuestionID", trace.detectedQuestionID ?? "None")
                diagnosticRow("generationTriggered", trace.generationTriggered ? "true" : "false")
                diagnosticRow("generationID", trace.generationID ?? "None")
                diagnosticRow("generationBlockedReason", trace.generationBlockedReason.isEmpty ? "None" : trace.generationBlockedReason)
                diagnosticRow("firstQuestionSuppressedReason", trace.firstQuestionSuppressedReason.isEmpty ? "None" : trace.firstQuestionSuppressedReason)
                diagnosticRow("providerStatus", trace.providerStatus.isEmpty ? "None" : trace.providerStatus)
                diagnosticRow("visibleSuggestionCreated", trace.visibleSuggestionCreated ? "true" : "false")
                diagnosticRow("currentGenerationState", trace.currentGenerationState.isEmpty ? "None" : trace.currentGenerationState)
                diagnosticRow("currentSuggestionExists", trace.currentSuggestionExists ? "true" : "false")
                if !trace.text.isEmpty {
                    Text(trace.text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            card("Current QA Binding", icon: "link") {
                let binding = appState.currentQABinding
                diagnosticRow("currentQuestionID", binding.currentQuestionID ?? "None")
                diagnosticRow("currentQuestionText", binding.currentQuestionText.isEmpty ? "None" : binding.currentQuestionText)
                diagnosticRow("currentSuggestionID", binding.currentSuggestionID ?? "None")
                diagnosticRow("currentSuggestionDetectedQuestionID", binding.currentSuggestionDetectedQuestionID ?? "None")
                diagnosticRow("currentSuggestionQuestionText", binding.currentSuggestionQuestionText.isEmpty ? "None" : binding.currentSuggestionQuestionText)
                diagnosticRow("activeGenerationID", binding.activeGenerationID ?? "None")
                diagnosticRow("activeGenerationQuestionID", binding.activeGenerationQuestionID ?? "None")
                diagnosticRow("bindingStatus", binding.bindingStatus.rawValue)
                diagnosticRow("lastAlignmentError", binding.lastAlignmentError.isEmpty ? "None" : binding.lastAlignmentError)
                diagnosticRow("detectedQuestionID", appState.lastDetectedQuestion?.id ?? "None")
                diagnosticRow("generationID", appState.activeGenerationID ?? "None")
                diagnosticRow("questionTextSnapshot", appState.currentPromptPrimaryQuestion.isEmpty ? "None" : appState.currentPromptPrimaryQuestion)
                diagnosticRow("questionIntent", appState.currentAnswerQuestionIntent?.rawValue ?? "None")
                diagnosticRow("promptQuestionText", appState.currentPromptQuestionText.isEmpty ? "None" : appState.currentPromptQuestionText)
                diagnosticRow("promptPrimaryQuestion", appState.currentPromptPrimaryQuestion.isEmpty ? "None" : appState.currentPromptPrimaryQuestion)
                diagnosticRow("promptContainsPreviousQuestion", appState.currentPromptContainsPreviousQuestion ? "true" : "false")
                diagnosticRow("previousQuestionIncluded", appState.currentPreviousQuestionIncluded ? "true" : "false")
                diagnosticRow("previousQuestionText", appState.currentPreviousQuestionText.isEmpty ? "None" : appState.currentPreviousQuestionText)
                diagnosticRow("contextBleedRisk", appState.currentContextBleedRisk.rawValue)
                diagnosticRow("ragChunkIDs", appState.currentRAGChunkIDs.isEmpty ? "None" : appState.currentRAGChunkIDs.joined(separator: ", "))
                diagnosticRow("ragChunkIntents", appState.currentRAGChunkIntents.isEmpty ? "None" : appState.currentRAGChunkIntents.map(\.rawValue).joined(separator: ", "))
                diagnosticRow("generationBlockedReason", appState.lastTranscriptQuestionGenerationTrace.generationBlockedReason.isEmpty ? "None" : appState.lastTranscriptQuestionGenerationTrace.generationBlockedReason)
                diagnosticRow("selectedSessionMode", appState.interviewSessionMode.rawValue)
                diagnosticRow("resolvedSessionMode", live.resolvedInterviewSessionPhase.rawValue)
                diagnosticRow("detectedSpeakerRole", live.detectedDialogueSpeakerRole.rawValue)
                diagnosticRow("detectedTurnType", live.detectedDialogueTurnType.rawValue)
                diagnosticRow("sourceChannel", live.lastDialogueSourceChannel.isEmpty ? "None" : live.lastDialogueSourceChannel)
                diagnosticRow("triggerDecision", appState.lastTriggerDecision.isEmpty ? "None" : appState.lastTriggerDecision)
                diagnosticRow("triggerReason", appState.lastTriggerReason.isEmpty ? "None" : appState.lastTriggerReason)
                diagnosticRow("suppressionReason", appState.lastSuppressionReason.isEmpty ? "None" : appState.lastSuppressionReason)
                diagnosticRow("lastModeTransition", live.lastModeTransition.isEmpty ? "None" : live.lastModeTransition)
                diagnosticRow("modeTransitionReason", live.lastModeTransitionReason.isEmpty ? "None" : live.lastModeTransitionReason)
                diagnosticRow("candidateQuestionsToPanelCount", "\(appState.candidateQuestionsToPanelCount)")
                diagnosticRow("interviewContextMode", appState.interviewContextMode.rawValue)
                diagnosticRow("answerPanelQuestions", appState.answerPanelQuestionsEnabled ? "true" : "false")
                diagnosticRow("suppressPresentation", appState.candidatePresentationMode == .suppressAnswers ? "true" : "false")
                diagnosticRow("suppressCandidateQuestions", appState.candidateAsksPanelMode == .suppressAnswers ? "true" : "false")
                diagnosticRow("firstQuestionSuppressedReason", appState.currentFirstQuestionSuppressedReason.isEmpty ? "None" : appState.currentFirstQuestionSuppressedReason)
                diagnosticRow("answerAlignmentVerdict", appState.currentSuggestion?.alignmentVerdict?.rawValue ?? "None")
                diagnosticRow("mismatchReason", appState.currentSuggestion?.mismatchReason ?? "None")
                diagnosticRow("promptTokenEstimate", appState.currentPromptTokenEstimate.map(String.init) ?? "None")
                diagnosticRow("answerIntent", appState.currentAnswerIntent?.rawValue ?? "None")
                diagnosticRow("expectedThemesMatched", appState.currentExpectedThemesMatched.isEmpty ? "None" : appState.currentExpectedThemesMatched.joined(separator: ", "))
                diagnosticRow("suspectedMismatchReason", appState.currentSuspectedMismatchReason.isEmpty ? "None" : appState.currentSuspectedMismatchReason)
                diagnosticRow("promptContextPreviews", appState.currentPromptContextPreviews.isEmpty ? "None" : appState.currentPromptContextPreviews.joined(separator: " | "))
                diagnosticRow("staleAnswerDiscardCount", "\(appState.staleAnswerDiscardCount)")
                diagnosticRow("answerQuestionMismatchCount", "\(appState.answerQuestionMismatchCount)")
                if appState.recentSuggestionAlignments.isEmpty {
                    diagnosticRow("recentSuggestions", "None")
                } else {
                    ForEach(appState.recentSuggestionAlignments) { record in
                        VStack(alignment: .leading, spacing: 4) {
                            diagnosticRow("detectedQuestionID", record.detectedQuestionID ?? "None")
                            diagnosticRow("questionText", record.questionText)
                            diagnosticRow("sayFirstPreview", record.sayFirstPreview)
                            diagnosticRow("alignmentScore", String(format: "%.2f", record.alignmentScore))
                            diagnosticRow("alignmentVerdict", record.alignmentVerdict.rawValue)
                            diagnosticRow("answerIntent", record.answerIntent.rawValue)
                            diagnosticRow("expectedThemesMatched", record.expectedThemesMatched.isEmpty ? "None" : record.expectedThemesMatched.joined(separator: ", "))
                            diagnosticRow("suspectedMismatchReason", record.suspectedMismatchReason.isEmpty ? "None" : record.suspectedMismatchReason)
                        }
                        Divider()
                    }
                }
            }

            card("Main Thread / Long Operations", icon: "cpu") {
                diagnosticRow("mainThreadHeartbeatAt", diagnosticTime(appState.mainThreadHeartbeatAt))
                diagnosticRow("mainThreadHeartbeatDelayMs", "\(appState.mainThreadHeartbeatDelayMs)")
                diagnosticRow("lastTranscriptIngestionMs", "\(appState.lastTranscriptIngestionMs)")
                diagnosticRow("lastQuestionClassificationMs", "\(appState.lastQuestionClassificationMs)")
                diagnosticRow("lastLongOperationName", appState.lastLongOperationName)
                diagnosticRow("lastLongOperationStartedAt", diagnosticTime(appState.lastLongOperationStartedAt))
                diagnosticRow("lastSQLiteOperation", appState.lastSQLiteOperation)
                diagnosticRow("lastRAGOperation", appState.lastRAGOperation)
                diagnosticRow("lastProviderOperation", appState.lastProviderOperation)
            }

            card("Generation Timestamps", icon: "timer") {
                diagnosticRow("startedAt", diagnosticTime(appState.currentGenerationTelemetry.startedAt))
                diagnosticRow("firstVisibleAt", diagnosticTime(appState.currentGenerationTelemetry.firstVisibleAt))
                diagnosticRow("fallbackShownAt", diagnosticTime(appState.currentGenerationTelemetry.fallbackShownAt))
                diagnosticRow("firstDeepSeekTokenAt", diagnosticTime(appState.currentGenerationTelemetry.firstDeepSeekTokenAt))
                diagnosticRow("firstKeyPointAt", diagnosticTime(appState.currentGenerationTelemetry.firstKeyPointAt))
                diagnosticRow("fullCardAt", diagnosticTime(appState.currentGenerationTelemetry.fullCardAt))
                diagnosticRow("dbPersistedAt", diagnosticTime(appState.currentGenerationTelemetry.dbPersistedAt))
                diagnosticRow("failureReason", appState.currentGenerationTelemetry.failureReason ?? "None")
            }
        }
    }

    private var audioTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card("Capture State", icon: "waveform.path.ecg") {
                diagnosticRow("captureMode", appState.captureMode.rawValue)
                diagnosticRow("currentCaptureRuntimeState", live.currentCaptureRuntimeState.displayName)
                diagnosticRow("liveState", appState.liveState.displayName)
                diagnosticRow("stopReason", live.stopReason?.rawValue ?? "None")
                diagnosticRow("streamNotRunningReason", appState.streamNotRunningReason ?? "None")
            }

            card("ASR Health", icon: "waveform.badge.mic") {
                diagnosticRow("recognitionRequestActive", appState.recognitionRequestActive ? "true" : "false")
                diagnosticRow("recognitionTaskActive", appState.recognitionTaskActive ? "true" : "false")
                diagnosticRow("systemASRTaskRunning", appState.systemASRTaskRunning ? "true" : "false")
                diagnosticRow("micASRTaskActive", appState.micASRTaskActive ? "true" : "false")
                diagnosticRow("systemASRTaskActive", appState.systemASRTaskActive ? "true" : "false")
                diagnosticRow("lastSystemAudioASRError", appState.lastSystemAudioASRError ?? "None")
            }

            card("Runtime Signals", icon: "dot.radiowaves.left.and.right") {
                health("systemCaptureRunning", appState.systemCaptureRunning)
                health("micCaptureRunning", appState.micCaptureRunning)
                health("anyCaptureRunning", appState.anyCaptureRunning)
                health("systemRecentBufferAlive", appState.systemRecentBufferAlive)
                health("micRecentBufferAlive", appState.micRecentBufferAlive)
            }

            card("Runtime Transcript Chain", icon: "point.3.connected.trianglepath.dotted") {
                let runtime = diagnosticsState.runtime
                diagnosticRow("chainStatus", appState.runtimeTranscriptChainStatus)
                diagnosticRow("audio_session_id", runtime.audioSessionID.isEmpty ? "None" : runtime.audioSessionID)
                diagnosticRow("audio_is_running", runtime.audioIsRunning ? "true" : "false")
                diagnosticRow("last_audio_buffer_at", diagnosticTime(runtime.lastAudioBufferAt))
                diagnosticRow("audio_buffer_count", "\(runtime.audioBufferCount)")
                diagnosticRow("last_asr_partial_at", diagnosticTime(runtime.lastASRPartialAt))
                diagnosticRow("last_asr_final_at", diagnosticTime(runtime.lastASRFinalAt))
                diagnosticRow("partial_transcript_count", "\(runtime.partialTranscriptCount)")
                diagnosticRow("final_transcript_count", "\(runtime.finalTranscriptCount)")
                diagnosticRow("last_question_candidate_at", diagnosticTime(runtime.lastQuestionCandidateAt))
                diagnosticRow("last_question_accepted_at", diagnosticTime(runtime.lastQuestionAcceptedAt))
                diagnosticRow("last_question_rejected_at", diagnosticTime(runtime.lastQuestionRejectedAt))
                diagnosticRow("last_generation_started_at", diagnosticTime(runtime.lastGenerationStartedAt))
                diagnosticRow("last_generation_rejected_reason", runtime.lastGenerationRejectedReason.isEmpty ? "None" : runtime.lastGenerationRejectedReason)
                diagnosticRow("rawTranscriptText", appState.rawTranscriptText.isEmpty ? "None" : appState.rawTranscriptText)
                diagnosticRow("partialTranscriptText", appState.partialTranscriptText.isEmpty ? "None" : appState.partialTranscriptText)
                diagnosticRow("finalTranscriptText", appState.finalTranscriptText.isEmpty ? "None" : appState.finalTranscriptText)
                diagnosticRow("displayTranscriptText", appState.displayTranscriptText.isEmpty ? "None" : appState.displayTranscriptText)
                diagnosticRow("lastAcceptedQuestionText", appState.lastAcceptedQuestionText.isEmpty ? "None" : appState.lastAcceptedQuestionText)
                diagnosticRow("traceMode", appState.settings.effectiveDiagnosticTraceMode.displayName)
                diagnosticRow("traceLogPath", diagnosticsState.traceLogURL.path)
                let traceWrites = diagnosticsState.traceWriteSnapshot
                diagnosticRow("tracePendingWrites", "\(traceWrites.pendingWriteCount)")
                diagnosticRow("tracePendingBytes", "\(traceWrites.pendingByteCount)")
                diagnosticRow("traceOverflowRejected", "\(traceWrites.overflowRejectedCount)")
                diagnosticRow("traceSealedRejected", "\(traceWrites.sealedRejectedCount)")
                diagnosticRow("traceFailedWrites", "\(traceWrites.failedWriteCount)")
                diagnosticRow("traceWriteAdmissionClosed", traceWrites.isSealed ? "true" : "false")
                ActionButton(
                    appState: appState,
                    actionID: ActionID.diagnosticsCopy,
                    title: "Copy Runtime Transcript Trace",
                    loadingTitle: "Copying...",
                    successTitle: "Trace Copied",
                    systemImage: "doc.on.doc"
                ) {
                    copyRuntimeTranscriptTrace()
                }
                InlineStatusBanner(appState.latestActionFeedback(for: ActionID.diagnosticsCopy))
                if diagnosticsState.recentEvents.isEmpty {
                    diagnosticRow("recentEvents", "None")
                } else {
                    ForEach(Array(diagnosticsState.recentEvents.suffix(8).reversed())) { event in
                        VStack(alignment: .leading, spacing: 4) {
                            diagnosticRow(event.name, event.text.isEmpty ? (event.reason.isEmpty ? "event" : event.reason) : event.text)
                            if let frameCount = event.frameCount {
                                diagnosticRow("frameCount", "\(frameCount)")
                            }
                            Divider()
                        }
                    }
                }
            }

            card("Runtime Persistence", icon: "externaldrive.badge.checkmark") {
                diagnosticRow("activeDatabasePath", appState.activeDatabasePath)
                diagnosticRow("persistenceState", appState.diagnosticPersistenceState)
                diagnosticRow("suggestionRowCount", "\(appState.diagnosticSuggestionRowCount)")
                diagnosticRow("latestSuggestionCreatedAt", appState.diagnosticLatestSuggestionCreatedAt)
                diagnosticRow("latestSuggestionQuestion", appState.diagnosticLatestSuggestionQuestionText)
                diagnosticRow("lastSQLiteOperation", appState.lastSQLiteOperation)
            }
        }
    }

    private var captureEventsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card("recent20CaptureEvents", icon: "list.bullet.rectangle") {
                if live.recent20CaptureEvents.isEmpty {
                    Text("No capture events logged yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(live.recent20CaptureEvents.reversed())) { event in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(event.timestamp, style: .time)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text(event.eventName)
                                    .font(.callout.weight(.semibold))
                                Spacer()
                            }
                            Text("\(event.stateBefore) -> \(event.stateAfter) [\(event.reason)]")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            Text("\(event.file):\(event.line) \(event.function)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private var latencyTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card("Current Latency", icon: "bolt.horizontal.fill") {
                diagnosticRow("ASR first partial", appState.asrFirstPartialMS.map { "\($0) ms" } ?? "Pending")
                diagnosticRow("ASR final", appState.asrFinalMS.map { "\($0) ms" } ?? "Pending")
                diagnosticRow("ASR best selected", appState.asrBestSelectedMS.map { "\($0) ms" } ?? "Pending")
                diagnosticRow("RAG retrieval", appState.ragRetrievalLatencyMS.map { "\($0) ms" } ?? "Pending")
                diagnosticRow("DeepSeek first token", appState.deepseekFirstTokenMS.map { "\($0) ms" } ?? "Pending")
                diagnosticRow("DeepSeek first visible", appState.deepseekFirstVisibleMS.map { "\($0) ms" } ?? "Pending")
                diagnosticRow("Soft fallback latency", appState.softFallbackLatencyMS.map { "\($0) ms" } ?? "Pending")
            }

            card("Last 10 Suggestions", icon: "chart.bar.xaxis") {
                diagnosticRow("Overall count", "\(diagnosticsState.latencyAveragesOverall.count)")
                diagnosticRow("Overall P50 first visible", diagnosticsState.latencyAveragesOverall.p50FirstVisibleMS.map { "\($0) ms" } ?? "None")
                diagnosticRow("Overall P90 first visible", diagnosticsState.latencyAveragesOverall.p90FirstVisibleMS.map { "\($0) ms" } ?? "None")
                diagnosticRow("DeepSeek count", "\(diagnosticsState.latencyAveragesDeepSeek.count)")
                diagnosticRow("DeepSeek P50 full card", diagnosticsState.latencyAveragesDeepSeek.p50FullCardMS.map { "\($0) ms" } ?? "None")
                diagnosticRow("DeepSeek P90 full card", diagnosticsState.latencyAveragesDeepSeek.p90FullCardMS.map { "\($0) ms" } ?? "None")
            }
        }
    }

    private var keychainTab: some View {
        card("Keychain Masked Status", icon: "key.fill") {
            diagnosticRow("keychainServiceName", settingsState.keychainServiceName)
            diagnosticRow("keychainDeepSeekAccount", settingsState.keychainDeepSeekAccount)
            diagnosticRow("keychainDeepSeekKeyExists", settingsState.keychainDeepSeekKeyExists ? "true" : "false")
            diagnosticRow("keychainMaskedKey", settingsState.keychainMaskedKey)
            diagnosticRow("keychainLastReadStatus", settingsState.keychainLastReadStatus)
            diagnosticRow("keychainLastWriteStatus", settingsState.keychainLastWriteStatus)
            diagnosticRow("keychainMigrationPerformed", settingsState.keychainMigrationPerformed ? "true" : "false")
            diagnosticRow("keychainLegacyItemFound", settingsState.keychainLegacyItemFound ? "true" : "false")
            diagnosticRow("keychainLegacyItemCount", "\(settingsState.keychainLegacyItemCount)")
            diagnosticRow("keychainMismatchStatus", settingsState.keychainMismatchStatus)
        }
    }

    private func card<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.headline)
            content()
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }

    private func diagnosticRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 210, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
            Spacer()
        }
        .font(.callout)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private func diagnosticTime(_ date: Date?) -> String {
        guard let date else { return "None" }
        return DateFormatter.localizedString(from: date, dateStyle: .none, timeStyle: .medium)
    }

    private func copyRuntimeTranscriptTrace() {
        appState.beginAction(ActionID.diagnosticsCopy, title: "Copying trace", message: "Copying recent runtime transcript trace as JSONL...")
        let trace = appState.runtimeTranscriptTraceExportText()
        guard !trace.isEmpty else {
            appState.warnAction(ActionID.diagnosticsCopy, title: "No trace yet", message: "Start listening or run a smoke test first.")
            return
        }
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(trace, forType: .string) {
            appState.completeAction(ActionID.diagnosticsCopy, title: "Trace copied", message: "Recent runtime transcript trace copied as JSONL.")
        } else {
            appState.failAction(ActionID.diagnosticsCopy, title: "Copy failed", message: "The clipboard did not accept the trace text.")
        }
    }

    private func health(_ title: String, _ active: Bool) -> some View {
        HStack {
            Image(systemName: active ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(active ? .green : .red)
            Text(title)
            Spacer()
            Text(active ? "true" : "false")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}
