import Foundation
import Testing
@testable import Hireva

@Suite(.serialized)
struct DynamicCandidateContextTests {
    @Test(arguments: [
        ("I deployed the service to production.", "I developed the service in a sandbox."),
        ("I deployed the service to production.", "I deployed the service to staging."),
        ("I deployed the service to production.", "I studied how to deploy the service to production."),
        ("I deployed the service to production and generated revenue.", "I deployed the service to production."),
        ("I ran the pipeline in production.", "I ran the pipeline in tests."),
        ("I ran the pipeline in production.", "I reviewed the pipeline for production readiness."),
        ("This allowed us to deploy the pipeline.", "I tested the pipeline."),
        ("I managed a large engineering team.", "Managed model inference benchmarks."),
        ("I controlled the production rollout.", "I reviewed the production rollout."),
        ("I managed a team of engineers.", "I worked on managed APIs with a team of engineers."),
        ("I trained the foundation model from scratch.", "Trained a task-specific classifier."),
        ("I trained the foundation model from scratch.", "I trained the foundation model using existing weights."),
        ("I have one million users.", "I have one thousand users."),
        ("I have one million users.", "I have two million users."),
        ("I have one million production users.", "Production users tested my prototype."),
        ("I deployed the pipeline to one million production users and generated revenue.",
         "Deployed the pipeline to production users and generated revenue."),
        ("I served 5 million users.", "I served 5 users."),
        ("I served 5 million users.", "I served 5 pilots with 2 million users."),
        ("I reduced latency by 15%.", "I reduced latency by 15 milliseconds."),
        ("I established a statistically significant improvement after correcting the protocol.",
         "I corrected the protocol and compared the results for statistical significance."),
        ("I established a statistically significant improvement after correcting the protocol.",
         "I established a significant improvement after correcting the protocol."),
        ("I found that the new ranking method outperformed the baseline.",
         "I found that the new ranking method never outperformed the baseline."),
        ("I filtered candidate poses after recognition.", "I selected candidate poses after recognition."),
        ("I proved the gain was real by identifying the apparent difference in the evaluation protocol.",
         "The apparent difference came from the evaluation protocol rather than a genuine improvement."),
        ("I found that the new ranking method outperformed the baseline.",
         "I found a protocol issue when comparing the new ranking method to the baseline."),
        ("I expected the change to help because the original baseline lacked error handling.",
         "I compared error handling in the original baseline and the new implementation."),
        ("I developed a ranking method that filters candidate poses after object recognition.",
         "I developed a ranking method that selects a candidate pose after object recognition."),
        ("My ranking approach improves selection by filtering candidate poses.",
         "My ranking approach selects a candidate pose."),
        ("This approach helped me distinguish genuine model improvements.",
         "The evaluation compared different approaches to measuring model improvements."),
        ("We are developing agents for inventory reconciliation.",
         "I compared agents for inventory reconciliation in a benchmark.")
    ])
    func relatedEvidenceDoesNotEstablishAResultOrMechanism(_ claim: String, _ related: String) {
        func validate(_ statement: String) -> AnswerGroundingDecision {
            AnswerClaimValidator().validate(answer: claim,
                candidateEvidence: [SyntheticContextFixtures.evidence(statement, type: .project)],
                opportunityEvidence: [SyntheticContextFixtures.evidence(claim, type: .responsibility)],
                domainKnowledge: [])
        }
        #expect(validate(related).unsupportedClaims == [claim])
        #expect(validate(claim).supportingCandidateEvidenceIDs.count == 1)
    }

    @Test(arguments: [
        "I would test whether the new method outperforms the baseline.",
        "I would test whether my new method outperforms the baseline.",
        "If we are developing an inventory service, I would clarify the requirements first.",
        "This approach filters candidates before scoring them.",
        "I would check whether the apparent gain was real.",
        "I would compare managed APIs with a local solution.",
        "I would run controlled pilots before deployment.",
        "This approach allowed them to deploy the pipeline to one million users.",
        "I need to clarify the production requirements.",
        "I would deploy the service to production after validation."
    ])
    func genericMethodsAndPlansDoNotRequirePastResults(_ answer: String) {
        #expect(AnswerClaimValidator().validate(answer: answer, candidateEvidence: [],
            opportunityEvidence: [], domainKnowledge: []).unsupportedClaims.isEmpty)
    }

    @Test
    func documentedDeploymentAndMetricsRemainSupported() {
        for (answer, source) in [
            ("I deployed the pipeline to a production pilot and generated revenue.",
             "Deployed the pipeline to a small production pilot and generated pilot revenue."),
            ("I reduced latency by 15.5%.", "Reduced latency by 15.5 percent."),
            ("I managed a team of six engineers.", "Led a team of six engineers.")
        ] {
            let result = AnswerClaimValidator().validate(answer: answer,
                candidateEvidence: [SyntheticContextFixtures.evidence(source, type: .project)],
                opportunityEvidence: [], domainKnowledge: [])
            #expect(result.supportingCandidateEvidenceIDs.count == 1, Comment(rawValue: answer))
        }
    }

    @Test
    func actionAndLimitationSurviveThePromptBudgetTogether() {
        let statements = [
            "Before this role I studied software engineering.",
            "I read about production deployment.",
            "My staging system differs from a production deployment.",
            "I operated an isolated staging service.",
            "I have not operated a customer production system."
        ]
        let rows = statements.enumerated().map {
            SyntheticContextFixtures.evidence($0.element, type: .experience, source: "scope-\($0.offset)")
        }
        let snapshot = InterviewContextSnapshot(id: "scope", sessionID: "session", candidateProfileID: "profile",
            candidateProfileVersion: 1, opportunityContextID: nil, opportunityContextVersion: nil,
            domainProfileID: "general", candidateEvidence: rows, opportunityEvidence: [], createdAt: Date())
        let question = "Have you operated a production system before?"
        let context = DynamicInterviewContextEngine().retrieveContext(question: question, snapshot: snapshot)
        let selected = QuestionIntentPromptPolicy.filterContext(context.context,
            intent: QuestionIntentPromptPolicy.intent(for: question))
        #expect(Set([rows[3].id, rows[4].id]).isSubset(of: selected.cvChunks.map(\.id)))
    }

    @Test
    func explicitProjectAndDissertationStaySeparateWithoutSplittingBroadQuestions() {
        let project = SyntheticContextFixtures.evidence("Compared the RiverMap project with its baseline.", type: .project)
        let thesis = SyntheticContextFixtures.evidence("My dissertation investigated data quality.", type: .project)
        let problem = SyntheticContextFixtures.evidence("Detected a protocol issue during evaluation.", type: .achievement)
        let fix = SyntheticContextFixtures.evidence("Corrected the protocol for paired evaluation.", type: .achievement)
        let rejected = SyntheticContextFixtures.evidence("RiverMap evaluation", type: .project, explicitness: .userRejected)
        var profile = SyntheticContextFixtures.backendProfile()
        profile.projects = [project, thesis, rejected]
        profile.achievements = [problem, fix]
        let snapshot = InterviewContextSnapshot(id: "scope", sessionID: "session", candidateProfileID: profile.id,
            candidateProfileVersion: 1, opportunityContextID: nil, opportunityContextVersion: nil,
            domainProfileID: "general", candidateEvidence: profile.projects + profile.achievements,
            opportunityEvidence: [], createdAt: Date())
        let engine = DynamicInterviewContextEngine()
        for (question, evidence) in [
            ("Why did you expect RiverMap to improve on the baseline?", project),
            ("Explain how your rivermap project worked.", project),
            ("What data quality problem did your dissertation address?", thesis)
        ] {
            #expect(engine.retrieveContext(question: question, snapshot: snapshot).candidateEvidenceIDs == [evidence.id])
            #expect(engine.retrieveCandidateEvidence(question: question, profile: profile, opportunity: nil).map(\.id) == [evidence.id])
        }
        let comparison = engine.retrieveContext(question: "Compare RiverMap with your dissertation.", snapshot: snapshot)
        #expect(Set([project.id, thesis.id]).isSubset(of: comparison.candidateEvidenceIDs))
        let broad = engine.retrieveContext(question: "How did you fix the evaluation problem?", snapshot: snapshot)
        #expect(Set([problem.id, fix.id]).isSubset(of: broad.candidateEvidenceIDs))
        #expect(!broad.candidateEvidenceIDs.contains(rejected.id))
    }

    @Test
    func syntheticProfileFixturesArePackagedAndDomainDistinct() throws {
        let names = [
            "robotics_phd_candidate_profile",
            "backend_candidate_profile",
            "data_scientist_candidate_profile",
            "product_manager_candidate_profile",
            "cybersecurity_candidate_profile",
            "biomedical_candidate_profile"
        ]
        var payloads: [String: String] = [:]
        for name in names {
            let url = try #require(Bundle.module.url(forResource: name, withExtension: "json"))
            let data = try Data(contentsOf: url)
            _ = try JSONSerialization.jsonObject(with: data)
            payloads[name] = String(decoding: data, as: UTF8.self)
        }

        #expect(payloads["backend_candidate_profile"]?.localizedCaseInsensitiveContains("Kafka") == true)
        #expect(payloads["backend_candidate_profile"]?.localizedCaseInsensitiveContains("tactile") == false)
        #expect(payloads["robotics_phd_candidate_profile"]?.localizedCaseInsensitiveContains("Kubernetes") == false)
        #expect(payloads["cybersecurity_candidate_profile"]?.localizedCaseInsensitiveContains("incident") == true)
        #expect(payloads["biomedical_candidate_profile"]?.localizedCaseInsensitiveContains("assay") == true)
    }

    @Test
    func newDatabaseHasNoCandidateSpecificDefault() throws {
        let database = try TestSupport.makeTemporaryDatabase(prefix: "DynamicContextEmpty")
        let repository = InterviewContextRepository(database: database)

        #expect(try repository.candidateProfiles().isEmpty)
        #expect(try repository.opportunityContexts().isEmpty)
    }

    @Test
    func profileEvidenceRoundTripsWithProvenanceAndReviewState() throws {
        let database = try TestSupport.makeTemporaryDatabase(prefix: "DynamicContextEvidence")
        let repository = InterviewContextRepository(database: database)
        let profile = SyntheticContextFixtures.backendProfile()
        try repository.saveCandidateProfile(profile)

        let loaded = try repository.candidateProfile(id: profile.id)
        let saved = try #require(loaded)
        #expect(saved.version == 1)
        #expect(saved.allEvidence.count == profile.allEvidence.count)
        #expect(saved.projects.first?.sourceDocumentID == "document-backend-project")
        #expect(saved.projects.first?.sourceChunkID == "backend-project")
        #expect(saved.projects.first?.explicitness == .explicit)

        let inferred = try #require(saved.skills.first(where: { $0.explicitness == .inferred }))
        try repository.updateEvidenceExplicitness(
            evidenceID: inferred.id,
            explicitness: .userConfirmed
        )
        #expect(try repository.candidateProfile(id: profile.id)?.skills.first(where: { $0.id == inferred.id })?.explicitness == .userConfirmed)
    }

    @Test
    func snapshotFreezesProfileAndOpportunityVersions() throws {
        let database = try TestSupport.makeTemporaryDatabase(prefix: "DynamicContextSnapshot")
        let repository = InterviewContextRepository(database: database)
        let session = try SessionRepository(database: database).createSession(mode: .mock, title: "Snapshot")
        let profile = SyntheticContextFixtures.roboticsProfile()
        let opportunity = SyntheticContextFixtures.roboticsOpportunity()
        try repository.saveCandidateProfile(profile)
        try repository.saveOpportunityContext(opportunity)

        let snapshot = try repository.createSnapshot(
            sessionID: session.id,
            candidateProfileID: profile.id,
            opportunityContextID: opportunity.id,
            domainProfileID: InterviewDomainID.roboticsResearch.rawValue
        )

        var changedProfile = profile
        changedProfile.version = 2
        changedProfile.projects.append(SyntheticContextFixtures.evidence(
            "A later profile edit",
            type: .project,
            source: "later-edit"
        ))
        try repository.saveCandidateProfile(changedProfile)

        let loaded = try repository.snapshot(id: snapshot.id)
        let stored = try #require(loaded)
        #expect(stored.candidateProfileVersion == 1)
        #expect(stored.opportunityContextVersion == 1)
        #expect(stored.candidateEvidence.count == profile.allEvidence.count)
        #expect(stored.candidateEvidence.contains(where: { $0.statement == "A later profile edit" }) == false)
    }

    @Test
    func switchingProfileCreatesNewSnapshotAndRejectsOldIdentity() throws {
        let database = try TestSupport.makeTemporaryDatabase(prefix: "DynamicContextSwitch")
        let repository = InterviewContextRepository(database: database)
        let session = try SessionRepository(database: database).createSession(mode: .mock, title: "Switch")
        let robotics = SyntheticContextFixtures.roboticsProfile()
        let backend = SyntheticContextFixtures.backendProfile()
        try repository.saveCandidateProfile(robotics)
        try repository.saveCandidateProfile(backend)

        let first = try repository.createSnapshot(
            sessionID: session.id,
            candidateProfileID: robotics.id,
            opportunityContextID: nil,
            domainProfileID: InterviewDomainID.roboticsResearch.rawValue
        )
        let second = try repository.createSnapshot(
            sessionID: session.id,
            candidateProfileID: backend.id,
            opportunityContextID: nil,
            domainProfileID: InterviewDomainID.softwareEngineering.rawValue
        )

        #expect(first.id != second.id)
        let old = GenerationIdentity(
            acceptedQuestionID: "question-a",
            generationID: "generation-a",
            sessionID: session.id,
            questionText: "Tell me about a difficult project.",
            promptPrimaryQuestion: "Tell me about a difficult project.",
            contextSnapshotID: first.id
        )
        let current = GenerationIdentity(
            acceptedQuestionID: "question-a",
            generationID: "generation-a",
            sessionID: session.id,
            questionText: "Tell me about a difficult project.",
            promptPrimaryQuestion: "Tell me about a difficult project.",
            contextSnapshotID: second.id
        )
        #expect(old.mismatchReason(comparedTo: current) == "context_snapshot_id_mismatch")
    }

    @Test @MainActor
    func switchingProfileCancelsActiveGenerationAndClearsLoadingUI() throws {
        let database = try TestSupport.makeTemporaryDatabase(prefix: "DynamicContextActiveSwitch")
        let appState = AppState(database: database)
        let robotics = SyntheticContextFixtures.roboticsProfile()
        let backend = SyntheticContextFixtures.backendProfile()
        try appState.interviewContextRepository.saveCandidateProfile(robotics)
        try appState.interviewContextRepository.saveCandidateProfile(backend)
        appState.refreshAll()
        appState.selectCandidateProfile(robotics.id)
        let session = try appState.createContextBoundSession(mode: .mock, title: "Active switch")
        appState.currentSession = session
        let question = DetectedQuestion(
            id: "active-switch-question",
            sessionID: session.id,
            questionText: "Tell me about a difficult project.",
            intent: .behavioral,
            answerStrategy: .directAnswer,
            confidence: 1,
            reason: "test",
            shouldTrigger: true,
            questionComplete: true,
            modelName: "test",
            promptVersion: "test-v1",
            isLocal: true,
            createdAt: Date()
        )
        let requestID = appState.generationCoordinator.beginRequest(triggerPath: .manualGenerate)
        appState.activateGeneration(
            question: question,
            generationID: "active-switch-generation",
            triggerPath: .manualGenerate,
            requestStart: Date(),
            source: .systemAudio,
            speaker: .interviewer,
            requestID: requestID
        )
        appState.beginAction(
            ActionID.generateAnswer,
            title: "Generating",
            message: "Waiting for provider"
        )
        appState.generationCoordinator.registerRequestTask(Task { try? await Task.sleep(for: .seconds(30)) }, requestID: requestID)

        appState.selectCandidateProfile(backend.id)

        #expect(appState.activeGenerationController == nil)
        #expect(appState.activeAITask == nil)
        #expect(appState.generationUIState == .idle)
        #expect(!appState.isActionLoading(ActionID.generateAnswer))
        #expect(appState.currentSuggestion == nil)
        #expect(appState.activeContextSnapshot?.candidateProfileID == backend.id)
    }

    @Test
    func legacyStaticFallbackCannotInventCandidateExperience() {
        let question = DetectedQuestion(
            id: "static-fallback-question",
            sessionID: "static-fallback-session",
            transcriptSegmentID: nil,
            questionText: "Tell me about the most difficult project you worked on.",
            intent: .projectDeepDive,
            answerStrategy: .projectWalkthrough,
            confidence: 0.9,
            shouldTrigger: true,
            questionComplete: true,
            modelName: "test",
            promptVersion: "test",
            createdAt: Date()
        )

        let fallback = ProjectGroundedFallbackPolicy.fallbackAnswer(for: question)
        #expect(fallback.sayFirst.isEmpty)
        #expect(fallback.keyPoints.isEmpty)
    }

    @Test
    func snapshotFallbackUsesOnlyFrozenCandidateEvidence() {
        let profile = SyntheticContextFixtures.backendProfile()
        let snapshot = InterviewContextSnapshot(
            id: "snapshot-fallback",
            sessionID: "snapshot-session",
            candidateProfileID: profile.id,
            candidateProfileVersion: profile.version,
            opportunityContextID: nil,
            opportunityContextVersion: nil,
            domainProfileID: InterviewDomainID.softwareEngineering.rawValue,
            candidateEvidence: profile.allEvidence,
            opportunityEvidence: [],
            createdAt: Date()
        )

        let result = DynamicInterviewContextEngine().profileSafeFallback(
            question: "Tell me about the most difficult project you worked on.",
            snapshot: snapshot
        )

        #expect(result.status == .grounded)
        #expect(result.answer.localizedCaseInsensitiveContains("microservice"))
        #expect(result.answer.localizedCaseInsensitiveContains("robot") == false)
        #expect(result.contextSnapshotID == snapshot.id)
        #expect(!result.candidateEvidenceIDs.isEmpty)
    }

    @Test
    func sameQuestionRetrievesMateriallyDifferentProfileEvidence() throws {
        let question = "Tell me about the most technically difficult project you worked on."
        let engine = DynamicInterviewContextEngine()
        let profiles = [
            SyntheticContextFixtures.roboticsProfile(),
            SyntheticContextFixtures.backendProfile(),
            SyntheticContextFixtures.dataScienceProfile(),
            SyntheticContextFixtures.productProfile()
        ]

        let answers = profiles.map { profile in
            engine.profileSafeFallback(
                question: question,
                domainProfile: .profile(for: SyntheticContextFixtures.domain(for: profile.id)),
                candidateProfile: profile,
                opportunityContext: nil,
                contextSnapshotID: "snapshot-\(profile.id)"
            )
        }

        #expect(answers.allSatisfy { $0.status == .grounded })
        #expect(Set(answers.map(\.answer)).count == profiles.count)
        #expect(answers[0].answer.localizedCaseInsensitiveContains("grasp"))
        #expect(answers[1].answer.localizedCaseInsensitiveContains("microservice"))
        #expect(answers[2].answer.localizedCaseInsensitiveContains("forecast"))
        #expect(answers[3].answer.localizedCaseInsensitiveContains("roadmap"))
    }

    @Test
    func backendProfileNeverReceivesRoboticsPersonalClaims() throws {
        let engine = DynamicInterviewContextEngine()
        let profile = SyntheticContextFixtures.backendProfile()
        let result = engine.profileSafeFallback(
            question: "How does your experience prepare you for this role?",
            domainProfile: .profile(for: .softwareEngineering),
            candidateProfile: profile,
            opportunityContext: SyntheticContextFixtures.backendOpportunity(),
            contextSnapshotID: "backend-snapshot"
        )

        #expect(result.answer.localizedCaseInsensitiveContains("microservice"))
        #expect(result.answer.localizedCaseInsensitiveContains("Kafka"))
        #expect(result.answer.localizedCaseInsensitiveContains("ROS2") == false)
        #expect(result.answer.localizedCaseInsensitiveContains("tactile") == false)
        #expect(result.answer.localizedCaseInsensitiveContains("grasp") == false)
        #expect(result.unsupportedClaims.isEmpty)
    }

    @Test
    func roboticsProfileNeverReceivesBackendPersonalClaims() throws {
        let engine = DynamicInterviewContextEngine()
        let result = engine.profileSafeFallback(
            question: "How does your experience prepare you for this research project?",
            domainProfile: .profile(for: .roboticsResearch),
            candidateProfile: SyntheticContextFixtures.roboticsProfile(),
            opportunityContext: SyntheticContextFixtures.roboticsOpportunity(),
            contextSnapshotID: "robotics-snapshot"
        )

        #expect(result.answer.localizedCaseInsensitiveContains("grasp"))
        #expect(result.answer.localizedCaseInsensitiveContains("Kafka") == false)
        #expect(result.answer.localizedCaseInsensitiveContains("Kubernetes") == false)
        #expect(result.unsupportedClaims.isEmpty)
    }

    @Test
    func missingSkillEvidenceDoesNotBecomeAClaimedGap() throws {
        let engine = DynamicInterviewContextEngine()
        let result = engine.profileSafeFallback(
            question: "What experience do you have with tactile sensing?",
            domainProfile: .profile(for: .roboticsResearch),
            candidateProfile: SyntheticContextFixtures.backendProfile(),
            opportunityContext: nil,
            contextSnapshotID: "backend-gap-snapshot"
        )

        #expect(result.status == .candidateEvidenceInsufficient)
        #expect(result.answer.localizedCaseInsensitiveContains("selected profile does not document"))
        #expect(result.answer.localizedCaseInsensitiveContains("I have no tactile") == false)
        #expect(result.unsupportedClaims.isEmpty)
    }

    @Test
    func opportunityRequirementsCannotBecomeCandidateAchievements() {
        let validator = AnswerClaimValidator()
        let opportunity = SyntheticContextFixtures.backendOpportunity()
        let decision = validator.validate(
            answer: "I led a Kubernetes migration that improved throughput by 40 percent.",
            candidateEvidence: [SyntheticContextFixtures.evidence("Built Java microservices", type: .experience)],
            opportunityEvidence: opportunity.allEvidence,
            domainKnowledge: []
        )

        #expect(decision.unsupportedClaims.count == 1)
        #expect(decision.supportingCandidateEvidenceIDs.isEmpty)
    }

    @Test
    func domainKnowledgeCannotBecomePersonalAchievement() {
        let validator = AnswerClaimValidator()
        let decision = validator.validate(
            answer: "I implemented tactile slip detection on a real robot.",
            candidateEvidence: [],
            opportunityEvidence: [],
            domainKnowledge: ["Tactile sensing can provide force, contact, slip, and pressure feedback."]
        )

        #expect(decision.unsupportedClaims.count == 1)
        #expect(decision.supportingCandidateEvidenceIDs.isEmpty)
    }

    @Test
    func relatedProjectEvidenceDoesNotSupportInventedObservedEvent() {
        let validator = AnswerClaimValidator()
        let decision = validator.validate(
            answer: "I observed object slips during recent vision-guided grasping experiments.",
            candidateEvidence: [
                SyntheticContextFixtures.evidence(
                    "Developed vision-guided grasping experiments",
                    type: .project
                )
            ],
            opportunityEvidence: [],
            domainKnowledge: []
        )

        #expect(decision.unsupportedClaims.count == 1)
        #expect(decision.supportingCandidateEvidenceIDs.isEmpty)
    }

    @Test
    func prospectiveIncidentPlanIsNotTreatedAsCompletedPersonalExperience() {
        let decision = AnswerClaimValidator().validate(
            answer: "I would coordinate the incident response while preserving evidence and keeping critical services available. I would document decisions and follow-up controls.",
            candidateEvidence: [],
            opportunityEvidence: [],
            domainKnowledge: []
        )

        #expect(decision.unsupportedClaims.isEmpty)
    }

    @Test
    func completedConfirmationNeedsCandidateEvidenceOfThatEvent() {
        let validator = AnswerClaimValidator()
        for answer in ["I confirmed the recovery result.", "We verified the restored configuration.",
                       "I have since confirmed the recovery result.", "I then verified the restored configuration.",
                       "I found that the database correctly reverted all changes.",
                       "I did verify the recovery result.", "We did confirm the restored configuration.",
                       "I did not verify the recovery result.", "I didn’t confirm the recovery result.",
                       "The metrics are unknown, but I did verify the recovery result.",
                       "The metrics are unknown, I confirmed the recovery result.",
                       "The metrics are unknown and I confirmed the recovery result.",
                       "It is unclear whether I verified the recovery speed, but I did verify the recovery result.",
                       "It is unclear whether I noted the recovery speed, but I noted the recovery result.",
                       "我确认了恢复结果。", "我们验证了恢复后的配置。"] {
            #expect(validator.validate(answer: answer, candidateEvidence: [],
                opportunityEvidence: [], domainKnowledge: []).unsupportedClaims.count == 1)
        }
        let tested = SyntheticContextFixtures.evidence(
            "I tested transaction rollback with deliberately injected failures.", type: .project)
        for answer in ["I confirmed transaction rollback with deliberately injected failures.",
                       "I verified transaction rollback with deliberately injected failures.",
                       "I found transaction rollback working with deliberately injected failures."] {
            let decision = validator.validate(answer: answer, candidateEvidence: [tested],
                opportunityEvidence: [], domainKnowledge: [])
            #expect(decision.unsupportedClaims.count == 1)
            #expect(decision.supportingCandidateEvidenceIDs.isEmpty)
        }
        for activity in ["tested", "validated", "evaluated"] {
            let source = SyntheticContextFixtures.evidence(
                "I \(activity) the recovery configuration after a failure.", type: .project)
            #expect(!validator.validate(answer: "I confirmed the recovery configuration after a failure.",
                candidateEvidence: [source], opportunityEvidence: [], domainKnowledge: []).unsupportedClaims.isEmpty)
        }
        let confirmedWithMissingMetrics = SyntheticContextFixtures.evidence(
            "Verified the recovery result after the failure, but no metrics were recorded.", type: .project)
        #expect(!validator.validate(answer: "I did not verify the recovery result after the failure.",
            candidateEvidence: [confirmedWithMissingMetrics], opportunityEvidence: [], domainKnowledge: []).unsupportedClaims.isEmpty)
        #expect(validator.validate(answer: "I did verify the recovery result after the failure.",
            candidateEvidence: [confirmedWithMissingMetrics], opportunityEvidence: [], domainKnowledge: []).unsupportedClaims.isEmpty)
        let unknownObservation = SyntheticContextFixtures.evidence(
            "It is unknown whether I noted the recovery result.", type: .project)
        #expect(!validator.validate(answer: "I noted the recovery result.",
            candidateEvidence: [unknownObservation], opportunityEvidence: [], domainKnowledge: []).unsupportedClaims.isEmpty)
        let futureSource = SyntheticContextFixtures.evidence(
            "I will confirm the recovery configuration after a failure.", type: .project)
        #expect(!validator.validate(answer: "I confirmed the recovery configuration after a failure.",
            candidateEvidence: [futureSource], opportunityEvidence: [], domainKnowledge: []).unsupportedClaims.isEmpty)
        #expect(!validator.validate(answer: "I would apply what I verified during the recovery test.",
            candidateEvidence: [], opportunityEvidence: [], domainKnowledge: []).unsupportedClaims.isEmpty)
        for (planned, completed) in [("我会验证：恢复结果。", "我验证了：恢复结果。"),
                                     ("我们将确认：恢复结果。", "我们确认了：恢复结果。")] {
            let source = SyntheticContextFixtures.evidence(planned, type: .project)
            #expect(!validator.validate(answer: completed, candidateEvidence: [source],
                opportunityEvidence: [], domainKnowledge: []).unsupportedClaims.isEmpty)
        }
        let chineseActivity = SyntheticContextFixtures.evidence("我测试了：恢复结果。", type: .project)
        #expect(!validator.validate(answer: "我发现了：恢复结果。", candidateEvidence: [chineseActivity],
            opportunityEvidence: [], domainKnowledge: []).unsupportedClaims.isEmpty)
    }

    @Test
    func explicitConfirmationSupportsItsRecordedResult() {
        for statement in ["I confirmed the recovery result after the failure.",
                          "We verified the restored configuration after the failure.",
                          "I found that the recovery restored the configuration after the failure.",
                          "I did verify the recovery result after the failure.",
                          "I did not verify the recovery result after the failure.",
                          "The metrics are unknown, but I did verify the recovery result after the failure.",
                          "我确认了故障后的恢复结果。", "我们验证了故障后恢复的配置。",
                          "我发现了故障后的恢复结果。"] {
            let source = SyntheticContextFixtures.evidence(statement, type: .project)
            let decision = AnswerClaimValidator().validate(answer: statement,
                candidateEvidence: [source], opportunityEvidence: [], domainKnowledge: [])
            #expect(decision.unsupportedClaims.isEmpty)
            #expect(decision.supportingCandidateEvidenceIDs == [source.id])
        }
    }

    @Test
    func prospectiveVerificationAndGeneralFactsDoNotInventPersonalResults() {
        for answer in ["I would verify the recovery result before proceeding.",
                       "We will confirm the configuration before proceeding.",
                       "I would check the verified configuration before proceeding.",
                       "I would rely on a confirmed recovery result before proceeding.",
                       "I would proceed only after the recovery result was verified.",
                       "I would inspect the found configuration before proceeding.",
                       "我会验证恢复结果。", "我们将确认恢复后的配置。",
                       "The verifier confirmed the restored configuration."] {
            let decision = AnswerClaimValidator().validate(answer: answer,
                candidateEvidence: [], opportunityEvidence: [], domainKnowledge: [])
            #expect(decision.unsupportedClaims.isEmpty)
            #expect(decision.supportingCandidateEvidenceIDs.isEmpty)
        }
    }

    @Test(arguments: [
        "I did not observe specific metrics or outcomes from that experiment.",
        "I didn't observe specific metrics or outcomes from that experiment.",
        "I didn’t observe specific metrics or outcomes from that experiment.",
        "We did not notice anomalies during the experiment.",
        "我们没有观察到实验的具体结果。"
    ])
    func pastObservationCannotBeInferredFromSourceSilence(_ answer: String) {
        let activity = SyntheticContextFixtures.evidence(
            "I tested transaction rollback with deliberately injected failures.", type: .project)
        let missingRecord = SyntheticContextFixtures.evidence(
            "The experiment has no recorded metrics, outcomes or observations.", type: .project)
        let observedWithMissingRecord = SyntheticContextFixtures.evidence(
            "I observed specific metrics during the experiment, but no outcomes were recorded.", type: .project)
        let unrelatedNegation = SyntheticContextFixtures.evidence(
            "I did not record any metrics, although I did observe specific metrics during the experiment.", type: .project)
        for sources in [[], [activity], [missingRecord], [observedWithMissingRecord], [unrelatedNegation]] {
            let decision = AnswerClaimValidator().validate(answer: answer,
                candidateEvidence: sources, opportunityEvidence: [], domainKnowledge: [])
            #expect(decision.unsupportedClaims == [answer])
            #expect(decision.supportingCandidateEvidenceIDs.isEmpty)
        }
    }

    @Test(arguments: [
        "I did not observe specific metrics or outcomes from that experiment.",
        "I didn’t observe specific metrics or outcomes from that experiment.",
        "We did not notice anomalies during the experiment.",
        "我们没有观察到实验的具体结果。"
    ])
    func explicitPastNegativeObservationSupportsTheRecordedDenial(_ statement: String) {
        let source = SyntheticContextFixtures.evidence(statement, type: .project)
        let decision = AnswerClaimValidator().validate(answer: statement,
            candidateEvidence: [source], opportunityEvidence: [], domainKnowledge: [])
        #expect(decision.unsupportedClaims.isEmpty)
        #expect(decision.supportingCandidateEvidenceIDs == [source.id])
    }

    @Test
    func affirmativePastObservationKeepsUnrelatedMissingRecordsSeparate() {
        let answer = "I did observe specific metrics during the experiment."
        for statement in ["I observed specific metrics during the experiment, but no outcomes were recorded.",
                          "Observed specific metrics during the experiment, but no outcomes were recorded."] {
            let source = SyntheticContextFixtures.evidence(statement, type: .project)
            let decision = AnswerClaimValidator().validate(answer: answer,
                candidateEvidence: [source], opportunityEvidence: [], domainKnowledge: [])
            #expect(decision.unsupportedClaims.isEmpty)
            #expect(decision.supportingCandidateEvidenceIDs == [source.id])
        }
        let activity = SyntheticContextFixtures.evidence("I tested the experiment.", type: .project)
        #expect(!AnswerClaimValidator().validate(answer: answer, candidateEvidence: [activity],
            opportunityEvidence: [], domainKnowledge: []).unsupportedClaims.isEmpty)
    }

    @Test(arguments: [
        "I would observe the experiment before proceeding.",
        "I would note the experiment conditions before proceeding.",
        "If I did verify the experiment result, I would repeat the experiment.",
        "I cannot confirm whether I verified the experiment result.",
        "I cannot confirm whether I noted the recovery result.",
        "I will not observe the experiment until the configuration is ready.",
        "If I did not observe anomalies, I would repeat the experiment.",
        "假如我没有观察到结果，我会再次检查实验配置。",
        "我看到结果后会再次检查实验配置。"
    ])
    func hypotheticalObservationDoesNotAssertPersonalHistory(_ answer: String) {
        let decision = AnswerClaimValidator().validate(answer: answer,
            candidateEvidence: [], opportunityEvidence: [], domainKnowledge: [])
        #expect(decision.unsupportedClaims.isEmpty)
        #expect(decision.supportingCandidateEvidenceIDs.isEmpty)
    }

    @Test
    func prospectivePlanStillChecksAnExplicitPastObservation() {
        let answer = "I will repeat the experiment because I did not observe specific metrics."
        let decision = AnswerClaimValidator().validate(answer: answer,
            candidateEvidence: [], opportunityEvidence: [], domainKnowledge: [])
        #expect(decision.unsupportedClaims == [answer])
    }

    @Test(arguments: [
        "I did not observe specific metrics or outcomes from that experiment.",
        "Since the specific recovery mechanism depends on the database implementation, I noted that the outcome varies based on how the system handles those injected errors.",
        "I did not verify specific recovery mechanisms or metrics, as those details depend on the underlying implementation."
    ])
    func liveFormalAnswerCannotTurnMissingObservationIntoPersonalDenial(_ denial: String) {
        let source = SyntheticContextFixtures.evidence(
            "I tested transaction rollback with deliberately injected failures.", type: .project)
        let answer = "In my database learning prototype, I tested transaction rollback by deliberately injecting failures. " + denial
        let grounding = AnswerClaimValidator().validate(answer: answer,
            candidateEvidence: [source], opportunityEvidence: [], domainKnowledge: [])
        #expect(grounding.unsupportedClaims == [denial])
        let snapshot = InterviewContextSnapshot(id: "negative-observation-snapshot", sessionID: "negative-observation-session",
            candidateProfileID: "negative-observation-profile", candidateProfileVersion: 1,
            opportunityContextID: nil, opportunityContextVersion: nil,
            domainProfileID: InterviewDomainID.softwareEngineering.rawValue,
            candidateEvidence: [source], opportunityEvidence: [], createdAt: Date())
        let question = DetectedQuestion(id: "negative-observation-question", sessionID: snapshot.sessionID,
            questionText: "In your prototype, how did you test transaction rollback?",
            intent: .projectDeepDive, answerStrategy: .projectWalkthrough, confidence: 1,
            shouldTrigger: true, questionComplete: true, modelName: "synthetic", promptVersion: "synthetic", createdAt: Date())
        let validation = LocalQwenAnswerValidationResult.validate(answer, question: question,
            interviewContextSnapshot: snapshot)
        #expect(!validation.accepted)
        #expect(validation.diagnostic == "unsupported_personal_claim")
        var task = InterviewTaskDescriptor(question: question.questionText, kind: .coding)
        task.criteria = ["Describe the rollback test"]
        let feedback = PracticeFeedback(covered: [.init(criterion: task.criteria[0], quote: answer)],
            missing: [], suggestions: [], followUp: nil, reason: "Scripted coverage only.", reference: answer)
        #expect(throws: (any Error).self) {
            try feedback.validated(answer: answer, task: task, evidence: [source])
        }
        let explicitEvent = SyntheticContextFixtures.evidence(denial, type: .project)
        #expect(throws: Never.self) {
            try feedback.validated(answer: answer, task: task, evidence: [source, explicitEvent])
        }
    }

    @Test(arguments: [
        "Since the specific failure conditions and recovery scope were not defined in my prototype, the outcome depends on the implementation details I chose.",
        "I will test it again, but the failure conditions were not defined in my prototype."
    ])
    func liveFormalAnswerCannotInventAnOwnedPrototypeState(_ denial: String) {
        let source = SyntheticContextFixtures.evidence(
            "I tested transaction rollback with deliberately injected failures.", type: .project)
        let answer = "I tested transaction rollback by deliberately injecting failures into my small database learning prototype to observe the behavior. " + denial
        let grounding = AnswerClaimValidator().validate(answer: answer,
            candidateEvidence: [source], opportunityEvidence: [], domainKnowledge: [])
        #expect(grounding.unsupportedClaims == [denial])
        let snapshot = InterviewContextSnapshot(id: "prototype-state-snapshot", sessionID: "prototype-state-session",
            candidateProfileID: "prototype-state-profile", candidateProfileVersion: 1,
            opportunityContextID: nil, opportunityContextVersion: nil,
            domainProfileID: InterviewDomainID.softwareEngineering.rawValue,
            candidateEvidence: [source], opportunityEvidence: [], createdAt: Date())
        let question = DetectedQuestion(id: "prototype-state-question", sessionID: snapshot.sessionID,
            questionText: "In your prototype, how did you test transaction rollback?",
            intent: .projectDeepDive, answerStrategy: .projectWalkthrough, confidence: 1,
            shouldTrigger: true, questionComplete: true, modelName: "synthetic", promptVersion: "synthetic", createdAt: Date())
        let validation = LocalQwenAnswerValidationResult.validate(answer, question: question,
            interviewContextSnapshot: snapshot)
        #expect(!validation.accepted)
        #expect(validation.diagnostic == "unsupported_personal_claim")
        var explicitlySupported = snapshot
        explicitlySupported.candidateEvidence.append(SyntheticContextFixtures.evidence(denial, type: .project))
        #expect(LocalQwenAnswerValidationResult.validate(answer, question: question,
            interviewContextSnapshot: explicitlySupported).accepted)
    }

    @Test
    func liveFormalAnswerCannotInventACompletedFocusActivity() {
        let source = SyntheticContextFixtures.evidence(
            "I built a small database learning prototype. I tested transaction rollback with deliberately injected failures. I compared concurrent updates and index trade offs in the prototype.", type: .project)
        let activity = "I focused on the behavior within the simulation environment rather than production conditions."
        let answer = "I tested transaction rollback by deliberately injecting failures into my prototype to observe how the system handled them. " + activity
        let snapshot = InterviewContextSnapshot(id: "focus-snapshot", sessionID: "focus-session",
            candidateProfileID: "focus-profile", candidateProfileVersion: 1,
            opportunityContextID: nil, opportunityContextVersion: nil,
            domainProfileID: InterviewDomainID.softwareEngineering.rawValue,
            candidateEvidence: [source], opportunityEvidence: [], createdAt: Date())
        let question = DetectedQuestion(id: "focus-question", sessionID: snapshot.sessionID,
            questionText: "In your prototype, how did you test transaction rollback?",
            intent: .projectDeepDive, answerStrategy: .projectWalkthrough, confidence: 1,
            shouldTrigger: true, questionComplete: true, modelName: "synthetic", promptVersion: "synthetic", createdAt: Date())
        #expect(AnswerClaimValidator().validate(answer: answer, candidateEvidence: [source],
            opportunityEvidence: [], domainKnowledge: []).unsupportedClaims == [activity])
        let validation = LocalQwenAnswerValidationResult.validate(answer, question: question, interviewContextSnapshot: snapshot)
        #expect(!validation.accepted && validation.diagnostic == "unsupported_personal_claim")
        var supported = snapshot
        supported.candidateEvidence.append(SyntheticContextFixtures.evidence(activity, type: .project))
        #expect(LocalQwenAnswerValidationResult.validate(answer, question: question, interviewContextSnapshot: supported).accepted)
        for plan in ["I will perform focused testing of the recovery path.",
                     "If I focused on simulation, I would still test production separately.",
                     "The other team focused on simulation behavior."] {
            #expect(AnswerClaimValidator().validate(answer: plan, candidateEvidence: [],
                opportunityEvidence: [], domainKnowledge: []).unsupportedClaims.isEmpty)
        }
    }

    @Test
    func liveFormalAnswerCannotInventAnActiveDefinitionDenial() {
        let source = SyntheticContextFixtures.evidence(
            "I built a small database learning prototype. I tested transaction rollback with deliberately injected failures. I compared concurrent updates and index trade offs in the prototype.", type: .project)
        let denial = "I did not specify the exact failure conditions or recovery mechanisms, so the behavior depends on the underlying implementation details."
        let answer = "I tested transaction rollback by deliberately injecting failures into my prototype to observe the behavior. " + denial
        let snapshot = InterviewContextSnapshot(id: "definition-action-snapshot", sessionID: "definition-action-session",
            candidateProfileID: "definition-action-profile", candidateProfileVersion: 1,
            opportunityContextID: nil, opportunityContextVersion: nil,
            domainProfileID: InterviewDomainID.softwareEngineering.rawValue,
            candidateEvidence: [source], opportunityEvidence: [], createdAt: Date())
        let question = DetectedQuestion(id: "definition-action-question", sessionID: snapshot.sessionID,
            questionText: "In your prototype, how did you test transaction rollback?",
            intent: .projectDeepDive, answerStrategy: .projectWalkthrough, confidence: 1,
            shouldTrigger: true, questionComplete: true, modelName: "synthetic", promptVersion: "synthetic", createdAt: Date())
        #expect(AnswerClaimValidator().validate(answer: answer, candidateEvidence: [source],
            opportunityEvidence: [], domainKnowledge: []).unsupportedClaims == [denial])
        let validation = LocalQwenAnswerValidationResult.validate(answer, question: question, interviewContextSnapshot: snapshot)
        #expect(!validation.accepted && validation.diagnostic == "unsupported_personal_claim")
        var supported = snapshot
        supported.candidateEvidence.append(SyntheticContextFixtures.evidence(denial, type: .project))
        #expect(LocalQwenAnswerValidationResult.validate(answer, question: question, interviewContextSnapshot: supported).accepted)
        let affirmative = SyntheticContextFixtures.evidence("I specified the exact failure conditions and recovery mechanisms.", type: .project)
        #expect(AnswerClaimValidator().validate(answer: denial, candidateEvidence: [affirmative],
            opportunityEvidence: [], domainKnowledge: []).unsupportedClaims == [denial])
        for hypothetical in ["I would specify the exact failure conditions before testing.",
                             "If I did not specify the failure conditions, the test would be incomplete.",
                             "The other engineer did not specify the failure conditions.",
                             "I would use a configuration that was specified by another engineer.",
                             "The available records do not specify the failure conditions."] {
            #expect(AnswerClaimValidator().validate(answer: hypothetical, candidateEvidence: [],
                opportunityEvidence: [], domainKnowledge: []).unsupportedClaims.isEmpty)
        }
    }

    @Test
    func anUnrecordedDefinitionDoesNotEstablishItsAbsence() {
        let claim = "The failure conditions were not defined in my prototype."
        for statement in ["There is no record of whether the failure conditions were defined in the prototype.",
                          "There is no record that the failure conditions were not defined in the prototype.",
                          "The failure conditions were defined in my prototype, but no test results were recorded."] {
            let source = SyntheticContextFixtures.evidence(statement, type: .project)
            let decision = AnswerClaimValidator().validate(answer: claim,
                candidateEvidence: [source], opportunityEvidence: [], domainKnowledge: [])
            #expect(decision.unsupportedClaims == [claim])
        }
        for statement in [claim, "I did not define the failure conditions in my prototype.",
                          "我的原型没有定义故障条件。", "我们的原型没有定义故障条件。"] {
            let source = SyntheticContextFixtures.evidence(statement, type: .project)
            let decision = AnswerClaimValidator().validate(answer: statement,
                candidateEvidence: [source], opportunityEvidence: [], domainKnowledge: [])
            #expect(decision.unsupportedClaims.isEmpty)
            #expect(decision.supportingCandidateEvidenceIDs == [source.id])
        }
        let source = SyntheticContextFixtures.evidence(
            "The failure conditions were defined in my prototype, but no test results were recorded.", type: .project)
        let affirmative = AnswerClaimValidator().validate(answer: "The failure conditions were defined in my prototype.",
            candidateEvidence: [source], opportunityEvidence: [], domainKnowledge: [])
        #expect(affirmative.unsupportedClaims.isEmpty)
        #expect(affirmative.supportingCandidateEvidenceIDs == [source.id])
        for answer in ["I will test it again because the failure conditions were not defined in my prototype.",
                       "I will test it again, but the failure conditions were not defined in my prototype.",
                       "My prototype's failure conditions were not defined."] {
            #expect(AnswerClaimValidator().validate(answer: answer, candidateEvidence: [],
                opportunityEvidence: [], domainKnowledge: []).unsupportedClaims == [answer])
        }
    }

    @Test(arguments: [
        "I would define the failure conditions in my prototype before testing.",
        "If failure conditions were not defined in my prototype, a later test would need them.",
        "If our prototype has no failure conditions, the design needs clarification.",
        "I would define a contract if the failure conditions were not defined in my prototype.",
        "The other team's prototype has no defined failure conditions.",
        "I would use a configuration that was defined by another engineer.",
        "In my prototype design, I would use a configuration that was defined by another engineer.",
        "I would use my prototype, but a configuration was defined by another engineer.",
        "如果我的原型没有定义故障条件，就需要澄清设计。",
        "我会在我的原型中定义故障条件。"
    ])
    func hypotheticalOwnedPrototypeStatesAreNotPersonalHistory(_ answer: String) {
        let decision = AnswerClaimValidator().validate(answer: answer,
            candidateEvidence: [], opportunityEvidence: [], domainKnowledge: [])
        #expect(decision.unsupportedClaims.isEmpty)
        #expect(decision.supportingCandidateEvidenceIDs.isEmpty)
    }

    @Test
    func liveFormalAnswerCannotUpgradeTestingIntoConfirmedSuccess() {
        // Closed synthetic GUI result: the source records testing, not its outcome.
        let source = SyntheticContextFixtures.evidence(
            "I tested transaction rollback with deliberately injected failures.", type: .project)
        let answer = "I tested transaction rollback in my prototype by deliberately injecting failures to observe the all-or-nothing behavior. I confirmed that the system rolled back to its previous state, ensuring no partial changes remained."
        let grounding = AnswerClaimValidator().validate(answer: answer,
            candidateEvidence: [source], opportunityEvidence: [], domainKnowledge: [])
        #expect(grounding.unsupportedClaims == ["I confirmed that the system rolled back to its previous state, ensuring no partial changes remained."])
        let snapshot = InterviewContextSnapshot(id: "confirmation-snapshot", sessionID: "confirmation-session",
            candidateProfileID: "confirmation-profile", candidateProfileVersion: 1,
            opportunityContextID: nil, opportunityContextVersion: nil,
            domainProfileID: InterviewDomainID.softwareEngineering.rawValue,
            candidateEvidence: [source], opportunityEvidence: [], createdAt: Date())
        let question = DetectedQuestion(id: "confirmation-question", sessionID: snapshot.sessionID,
            questionText: "In your prototype, how did you test transaction rollback when a step failed?",
            intent: .projectDeepDive, answerStrategy: .projectWalkthrough, confidence: 1,
            shouldTrigger: true, questionComplete: true, modelName: "synthetic", promptVersion: "synthetic", createdAt: Date())
        let validation = LocalQwenAnswerValidationResult.validate(answer, question: question,
            interviewContextSnapshot: snapshot)
        #expect(!validation.accepted)
        #expect(validation.diagnostic == "unsupported_personal_claim")
        // A bounded primary-prompt diagnostic produced this different outcome
        // verb. Its public formal response is still a completed finding.
        let findingAnswer = "I tested transaction rollback in my prototype by deliberately injecting failures to observe the system's behavior. I found that the database correctly reverted all changes when an operation failed before the commit."
        let finding = AnswerClaimValidator().validate(answer: findingAnswer,
            candidateEvidence: [source], opportunityEvidence: [], domainKnowledge: [])
        #expect(finding.unsupportedClaims == ["I found that the database correctly reverted all changes when an operation failed before the commit."])
        let findingValidation = LocalQwenAnswerValidationResult.validate(findingAnswer, question: question,
            interviewContextSnapshot: snapshot)
        #expect(!findingValidation.accepted)
        #expect(findingValidation.diagnostic == "unsupported_personal_claim")
    }

    @Test
    func prospectivePlanStillValidatesReferencedPastExperience() {
        let decision = AnswerClaimValidator().validate(
            answer: "I would apply what I built during a clinical deployment.",
            candidateEvidence: [SyntheticContextFixtures.evidence("Worked with SQL reporting", type: .experience)],
            opportunityEvidence: [],
            domainKnowledge: []
        )

        #expect(decision.unsupportedClaims.count == 1)
        #expect(decision.supportingCandidateEvidenceIDs.isEmpty)
    }

    @Test
    func noProfileProducesContextMissingInsteadOfFabricatedStory() {
        let result = DynamicInterviewContextEngine().profileSafeFallback(
            question: "Why are you a strong fit?",
            domainProfile: .profile(for: .general),
            candidateProfile: nil,
            opportunityContext: SyntheticContextFixtures.backendOpportunity(),
            contextSnapshotID: "missing-profile-snapshot"
        )

        #expect(result.status == .candidateContextMissing)
        #expect(result.answer.isEmpty)
        #expect(result.groundingDecision == "candidate_context_missing")
    }

    @Test
    func sameCandidateAdaptsAnswerToDifferentOpportunityRequirements() {
        let engine = DynamicInterviewContextEngine()
        let profile = SyntheticContextFixtures.backendProfile()
        let opportunities = [
            SyntheticContextFixtures.opportunity(
                id: "api-role",
                title: "Backend Engineer",
                requirement: "Improve distributed API performance and service reliability"
            ),
            SyntheticContextFixtures.opportunity(
                id: "platform-role",
                title: "Data Platform Engineer",
                requirement: "Operate Kafka and Kubernetes data infrastructure"
            ),
            SyntheticContextFixtures.opportunity(
                id: "manager-role",
                title: "Engineering Manager",
                requirement: "Lead delivery planning and cross-team technical decisions"
            )
        ]

        let answers = opportunities.map { opportunity in
            engine.profileSafeFallback(
                question: "Why are you a strong fit?",
                domainProfile: .profile(for: .softwareEngineering),
                candidateProfile: profile,
                opportunityContext: opportunity,
                contextSnapshotID: "snapshot-\(opportunity.id)"
            )
        }

        #expect(Set(answers.map(\.answer)).count == opportunities.count)
        #expect(answers[0].answer.localizedCaseInsensitiveContains("API performance"))
        #expect(answers[1].answer.localizedCaseInsensitiveContains("Kafka"))
        #expect(answers[2].answer.localizedCaseInsensitiveContains("delivery planning"))
        #expect(answers.allSatisfy { $0.unsupportedClaims.isEmpty })
    }

    @Test
    func concurrentSessionsKeepSnapshotsAndFallbackEvidenceIsolated() throws {
        let database = try TestSupport.makeTemporaryDatabase(prefix: "DynamicContextConcurrent")
        let contexts = InterviewContextRepository(database: database)
        let sessions = SessionRepository(database: database)
        let robotics = SyntheticContextFixtures.roboticsProfile()
        let backend = SyntheticContextFixtures.backendProfile()
        try contexts.saveCandidateProfile(robotics)
        try contexts.saveCandidateProfile(backend)

        let sessionA = try sessions.createSession(
            mode: .mock,
            title: "Robotics session",
            contextSelection: InterviewContextSelection(
                candidateProfileID: robotics.id,
                opportunityContextID: nil,
                domainProfileID: .roboticsResearch
            )
        )
        let sessionB = try sessions.createSession(
            mode: .mock,
            title: "Backend session",
            contextSelection: InterviewContextSelection(
                candidateProfileID: backend.id,
                opportunityContextID: nil,
                domainProfileID: .softwareEngineering
            )
        )
        let snapshotAID = try #require(sessionA.contextSnapshotID)
        let snapshotBID = try #require(sessionB.contextSnapshotID)
        let snapshotA = try #require(try contexts.snapshot(id: snapshotAID))
        let snapshotB = try #require(try contexts.snapshot(id: snapshotBID))
        let engine = DynamicInterviewContextEngine()
        let question = "Tell me about the most technically difficult project you worked on."
        let answerA = engine.profileSafeFallback(question: question, snapshot: snapshotA)
        let answerB = engine.profileSafeFallback(question: question, snapshot: snapshotB)

        #expect(snapshotA.id != snapshotB.id)
        #expect(snapshotA.sessionID == sessionA.id)
        #expect(snapshotB.sessionID == sessionB.id)
        #expect(answerA.answer.localizedCaseInsensitiveContains("grasp"))
        #expect(answerA.answer.localizedCaseInsensitiveContains("Kafka") == false)
        #expect(answerB.answer.localizedCaseInsensitiveContains("microservice"))
        #expect(answerB.answer.localizedCaseInsensitiveContains("ROS2") == false)

        let identityA = GenerationIdentity(
            acceptedQuestionID: "question-a",
            generationID: "generation-a",
            sessionID: sessionA.id,
            questionText: question,
            promptPrimaryQuestion: question,
            contextSnapshotID: snapshotA.id
        )
        let identityB = GenerationIdentity(
            acceptedQuestionID: "question-a",
            generationID: "generation-a",
            sessionID: sessionB.id,
            questionText: question,
            promptPrimaryQuestion: question,
            contextSnapshotID: snapshotB.id
        )
        #expect(identityA.mismatchReason(comparedTo: identityB) == "session_id_mismatch")
    }

    @Test
    func heldOutProfilesGeneraliseWithoutDomainSpecificProductionRules() {
        let engine = DynamicInterviewContextEngine()
        let heldOut = [
            SyntheticContextFixtures.cybersecurityProfile(),
            SyntheticContextFixtures.biomedicalProfile()
        ]

        let results = heldOut.map { profile in
            engine.profileSafeFallback(
                question: "Describe a difficult technical problem.",
                domainProfile: .profile(for: .general),
                candidateProfile: profile,
                opportunityContext: nil,
                contextSnapshotID: "held-out-\(profile.id)"
            )
        }

        #expect(results[0].answer.localizedCaseInsensitiveContains("incident"))
        #expect(results[1].answer.localizedCaseInsensitiveContains("assay"))
        #expect(results.allSatisfy { $0.unsupportedClaims.isEmpty })
        #expect(results.allSatisfy { !$0.answer.localizedCaseInsensitiveContains("ROS2") })
        #expect(results.allSatisfy { !$0.answer.localizedCaseInsensitiveContains("Kafka") })
    }

    @Test
    func improvementAndDatasetFallbacksStayAlignedWithoutInventingMissingImplementationFacts() {
        let engine = DynamicInterviewContextEngine()
        let profile = SyntheticContextFixtures.backendProfile()

        let improvementQuestion = "If you had one more month to improve the service, what would you improve first?"
        let improvement = engine.profileSafeFallback(
            question: improvementQuestion,
            domainProfile: .profile(for: .softwareEngineering),
            candidateProfile: profile,
            opportunityContext: nil,
            contextSnapshotID: "improvement-snapshot"
        )
        let improvementAlignment = QuestionAnswerAlignmentEvaluator.evaluate(
            questionText: improvementQuestion,
            answerText: improvement.answer,
            sayFirst: improvement.answer
        )

        #expect(improvement.unsupportedClaims.isEmpty)
        #expect(improvement.answer.localizedCaseInsensitiveContains("first priority"))
        #expect(improvement.answer.localizedCaseInsensitiveContains("validate"))
        #expect(improvementAlignment.verdict == .aligned)

        let datasetQuestion = "How did you migrate the data format and validate the converted records?"
        let dataset = engine.profileSafeFallback(
            question: datasetQuestion,
            domainProfile: .profile(for: .softwareEngineering),
            candidateProfile: profile,
            opportunityContext: nil,
            contextSnapshotID: "dataset-snapshot"
        )
        let datasetAlignment = QuestionAnswerAlignmentEvaluator.evaluate(
            questionText: datasetQuestion,
            answerText: dataset.answer,
            sayFirst: dataset.answer
        )

        #expect(dataset.unsupportedClaims.isEmpty)
        #expect(dataset.answer.localizedCaseInsensitiveContains("does not document"))
        #expect(dataset.answer.localizedCaseInsensitiveContains("converted"))
        #expect(dataset.answer.localizedCaseInsensitiveContains("validated"))
        #expect(datasetAlignment.verdict == .aligned)

        let walkthroughQuestion = "Can you explain your distributed microservice project from end to end?"
        let walkthrough = engine.profileSafeFallback(
            question: walkthroughQuestion,
            domainProfile: .profile(for: .softwareEngineering),
            candidateProfile: profile,
            opportunityContext: nil,
            contextSnapshotID: "walkthrough-snapshot"
        )
        let walkthroughAlignment = QuestionAnswerAlignmentEvaluator.evaluate(
            questionText: walkthroughQuestion,
            answerText: walkthrough.answer,
            sayFirst: walkthrough.answer
        )

        #expect(walkthrough.unsupportedClaims.isEmpty)
        #expect(walkthrough.answer.localizedCaseInsensitiveContains("microservice"))
        #expect(walkthrough.answer.localizedCaseInsensitiveContains("result or validation"))
        #expect(walkthroughAlignment.verdict == .aligned)
    }

    @Test
    func structuredExtractionSeparatesCandidateFactsFromOpportunityRequirements() {
        let extractor = StructuredEvidenceExtractor()
        let resume = extractor.extract(
            documentID: "resume-document",
            classification: .resume,
            content: """
            Education
            MSc in Computer Science.
            Projects
            Built a fault-tolerant event processing service with Kafka.
            Skills
            Java, PostgreSQL, Kubernetes.
            Development area
            Limited hands-on mobile development experience.
            """
        )
        let opportunity = extractor.extract(
            documentID: "job-document",
            classification: .jobDescription,
            content: """
            Senior Platform Engineer
            Required skills: Go, Kubernetes, distributed systems.
            Responsibilities: improve API reliability and production observability.
            """
        )

        #expect(resume.candidateEvidence.contains(where: { $0.evidenceType == .education }))
        #expect(resume.candidateEvidence.contains(where: { $0.evidenceType == .project }))
        #expect(resume.candidateEvidence.contains(where: { $0.evidenceType == .declaredGap }))
        #expect(resume.opportunityEvidence.isEmpty)
        #expect(opportunity.candidateEvidence.isEmpty)
        #expect(opportunity.opportunityEvidence.contains(where: { $0.evidenceType == .requiredSkill }))
        #expect(opportunity.opportunityEvidence.contains(where: { $0.evidenceType == .responsibility }))
        #expect(resume.candidateEvidence.allSatisfy { $0.sourceDocumentID == "resume-document" })
        #expect(resume.candidateEvidence.allSatisfy { $0.sourceChunkID != nil && $0.sourceSpan != nil })
    }

    @Test
    func extractionCacheKeyUsesDocumentHashAndOwnerVersion() {
        let extractor = StructuredEvidenceExtractor()
        let first = extractor.cacheKey(
            content: "Built a generic service.",
            classification: .resume,
            ownerVersion: 1
        )
        let same = extractor.cacheKey(
            content: "Built a generic service.",
            classification: .resume,
            ownerVersion: 1
        )
        let newVersion = extractor.cacheKey(
            content: "Built a generic service.",
            classification: .resume,
            ownerVersion: 2
        )

        #expect(first == same)
        #expect(first != newVersion)
    }

    @Test
    func sessionCreationBindsExactlyOneImmutableContextSnapshot() throws {
        let database = try TestSupport.makeTemporaryDatabase(prefix: "DynamicContextSession")
        let contexts = InterviewContextRepository(database: database)
        let sessions = SessionRepository(database: database)
        let profile = SyntheticContextFixtures.backendProfile()
        let opportunity = SyntheticContextFixtures.backendOpportunity()
        try contexts.saveCandidateProfile(profile)
        try contexts.saveOpportunityContext(opportunity)

        let session = try sessions.createSession(
            mode: .mock,
            title: "Bound session",
            contextSelection: InterviewContextSelection(
                candidateProfileID: profile.id,
                opportunityContextID: opportunity.id,
                domainProfileID: .softwareEngineering
            )
        )

        let snapshotID = try #require(session.contextSnapshotID)
        let stored = try #require(try contexts.snapshot(id: snapshotID))
        #expect(stored.sessionID == session.id)
        #expect(stored.candidateProfileID == profile.id)
        #expect(stored.opportunityContextID == opportunity.id)
        #expect(try contexts.snapshots(sessionID: session.id).count == 1)
    }

    @Test
    func suggestionPersistenceRetainsContextAndEvidenceProvenance() throws {
        let database = try TestSupport.makeTemporaryDatabase(prefix: "DynamicContextSuggestion")
        let contexts = InterviewContextRepository(database: database)
        let sessions = SessionRepository(database: database)
        let suggestions = SuggestionRepository(database: database)
        let profile = SyntheticContextFixtures.backendProfile()
        try contexts.saveCandidateProfile(profile)
        let session = try sessions.createSession(
            mode: .mock,
            title: "Provenance",
            contextSelection: InterviewContextSelection(
                candidateProfileID: profile.id,
                opportunityContextID: nil,
                domainProfileID: .softwareEngineering
            )
        )
        let snapshotID = try #require(session.contextSnapshotID)
        var card = SuggestionCard(
            id: "dynamic-card",
            sessionID: session.id,
            questionID: nil,
            strategy: "Evidence-first",
            sayFirst: "My selected evidence describes distributed services.",
            keyPoints: [],
            followUpReady: [],
            confidence: 0.9,
            caution: nil,
            evidenceUsed: [],
            riskLevel: .low,
            modelName: "test",
            promptVersion: "test",
            rawJSON: nil,
            createdAt: Date()
        )
        card.contextSnapshotID = snapshotID
        card.candidateProfileID = profile.id
        card.candidateProfileVersion = profile.version
        card.domainProfileID = InterviewDomainID.softwareEngineering.rawValue
        card.candidateEvidenceIDs = profile.allEvidence.prefix(2).map(\.id)
        card.opportunityEvidenceIDs = []
        card.groundingDecision = "supported_by_candidate_evidence"
        card.unsupportedClaimCount = 0
        card.contextIsolationStatus = "matched"

        try suggestions.saveSuggestionCard(card)

        let stored = try #require(try suggestions.suggestions(sessionID: session.id).first)
        #expect(stored.contextSnapshotID == snapshotID)
        #expect(stored.candidateProfileID == profile.id)
        #expect(stored.candidateEvidenceIDs == card.candidateEvidenceIDs)
        #expect(stored.groundingDecision == "supported_by_candidate_evidence")
        #expect(stored.unsupportedClaimCount == 0)
    }

    @Test @MainActor
    func appStateDocumentIngestionCreatesSelectableProfilesWithoutPersonalDefaults() throws {
        let database = try TestSupport.makeTemporaryDatabase(prefix: "DynamicContextAppState")
        let appState = AppState(database: database, dialogueDefaults: nil)
        #expect(appState.candidateProfiles.isEmpty)
        #expect(appState.activeCandidateProfileID == nil)

        appState.saveDocument(
            type: .cv,
            title: "Backend Resume",
            content: String(repeating: "Projects\nBuilt reliable Java microservices with Kafka and PostgreSQL.\n", count: 3)
        )
        #expect(appState.candidateProfiles.count == 1)
        #expect(appState.activeCandidateProfileID == appState.candidateProfiles.first?.id)
        #expect(appState.candidateProfiles.first?.projects.contains(where: { $0.statement.localizedCaseInsensitiveContains("Kafka") }) == true)
        let persistedChunkIDs = Set(try DocumentRepository(database: database).chunks(type: .cv).map(\.id))
        let evidenceChunkIDs = Set(appState.candidateProfiles.first?.allEvidence.compactMap(\.sourceChunkID) ?? [])
        #expect(!evidenceChunkIDs.isEmpty)
        #expect(evidenceChunkIDs.isSubset(of: persistedChunkIDs))

        appState.saveDocument(
            type: .jobDescription,
            title: "Platform Role",
            content: String(repeating: "Required skills\nKubernetes and distributed systems.\nResponsibilities\nImprove API reliability.\n", count: 3)
        )
        #expect(appState.opportunityContexts.count == 1)
        #expect(appState.activeOpportunityContextID == appState.opportunityContexts.first?.id)
        #expect(appState.contextReadiness.status == .ready)
    }

    @Test @MainActor
    func appStateProfileSwitchCreatesNewSessionSnapshot() throws {
        let database = try TestSupport.makeTemporaryDatabase(prefix: "DynamicContextAppStateSwitch")
        let contexts = InterviewContextRepository(database: database)
        let robotics = SyntheticContextFixtures.roboticsProfile()
        let backend = SyntheticContextFixtures.backendProfile()
        try contexts.saveCandidateProfile(robotics)
        try contexts.saveCandidateProfile(backend)
        let appState = AppState(database: database, dialogueDefaults: nil)
        appState.selectCandidateProfile(robotics.id)
        appState.selectInterviewDomain(.roboticsResearch)
        let session = try appState.createContextBoundSession(mode: .mock, title: "Switch")
        let firstSnapshotID = try #require(session.contextSnapshotID)
        appState.currentSession = session

        appState.selectCandidateProfile(backend.id)
        appState.selectInterviewDomain(.softwareEngineering)

        let secondSnapshotID = try #require(appState.currentSession?.contextSnapshotID)
        #expect(firstSnapshotID != secondSnapshotID)
        #expect(try contexts.snapshots(sessionID: session.id).count == 3)
        #expect(appState.activeContextSnapshot?.candidateProfileID == backend.id)
    }

    @Test @MainActor
    func contextChangesDoNotRewriteEndedSessionSnapshot() throws {
        let database = try TestSupport.makeTemporaryDatabase(prefix: "DynamicContextEndedSession")
        let contexts = InterviewContextRepository(database: database)
        let robotics = SyntheticContextFixtures.roboticsProfile()
        let backend = SyntheticContextFixtures.backendProfile()
        try contexts.saveCandidateProfile(robotics)
        try contexts.saveCandidateProfile(backend)

        let appState = AppState(database: database, dialogueDefaults: nil)
        appState.selectCandidateProfile(robotics.id)
        appState.selectInterviewDomain(.roboticsResearch)
        var session = try appState.createContextBoundSession(mode: .mock, title: "Completed session")
        let originalSnapshotID = try #require(session.contextSnapshotID)
        appState.currentSession = session

        try appState.sessionRepository.endSession(id: session.id)
        session.endedAt = Date()
        appState.currentSession = session

        appState.selectCandidateProfile(backend.id)
        appState.selectInterviewDomain(.softwareEngineering)

        let persisted = try #require(try appState.sessionRepository.session(id: session.id))
        #expect(persisted.endedAt != nil)
        #expect(persisted.contextSnapshotID == originalSnapshotID)
        #expect(appState.currentSession?.contextSnapshotID == originalSnapshotID)
        #expect(try contexts.snapshots(sessionID: session.id).count == 1)
        #expect(appState.activeCandidateProfileID == backend.id)
    }

    @Test @MainActor
    func displayBoundaryRejectsUnsupportedPersonalClaimsFromProvider() throws {
        let database = try TestSupport.makeTemporaryDatabase(prefix: "DynamicContextDisplayGuard")
        let contexts = InterviewContextRepository(database: database)
        let profile = SyntheticContextFixtures.backendProfile()
        try contexts.saveCandidateProfile(profile)
        let appState = AppState(database: database, dialogueDefaults: nil)
        appState.selectCandidateProfile(profile.id)
        appState.selectInterviewDomain(.softwareEngineering)
        let session = try appState.createContextBoundSession(mode: .mock, title: "Guard")
        let snapshotID = try #require(session.contextSnapshotID)
        let question = DetectedQuestion(
            id: "guard-question",
            sessionID: session.id,
            transcriptSegmentID: nil,
            questionText: "Tell me about the most difficult project you worked on.",
            intent: .projectDeepDive,
            answerStrategy: .projectWalkthrough,
            confidence: 0.9,
            shouldTrigger: true,
            questionComplete: true,
            modelName: "test",
            promptVersion: "test",
            createdAt: Date()
        )
        appState.setActiveQuestionForTesting(question)

        func card(answer: String, id: String) -> SuggestionCard {
            var value = SuggestionCard(
                id: id,
                sessionID: session.id,
                questionID: question.id,
                strategy: "test",
                sayFirst: answer,
                keyPoints: [],
                followUpReady: [],
                confidence: 0.9,
                caution: nil,
                evidenceUsed: [],
                riskLevel: .low,
                modelName: "test",
                promptVersion: "test",
                rawJSON: nil,
                createdAt: Date()
            )
            value.questionText = question.questionText
            value.promptQuestionText = question.questionText
            value.promptPrimaryQuestion = question.questionText
            value.contextSnapshotID = snapshotID
            return value
        }

        let unsupported = card(
            answer: "I implemented tactile control on a physical robot and improved grasp success by 40 percent.",
            id: "unsupported-card"
        )
        #expect(appState.applySuggestionIfAlignedForTesting(unsupported, question: question, generationID: nil) == false)

        let supported = card(
            answer: "I reduced API latency by redesigning a distributed microservice data path.",
            id: "supported-card"
        )
        let supportedAccepted = appState.applySuggestionIfAlignedForTesting(supported, question: question, generationID: nil)
        #expect(supportedAccepted, "Display guard error: \(appState.lastAlignmentError)")
        #expect(appState.currentSuggestion?.groundingDecision == "supported_by_candidate_evidence")
        #expect(appState.currentSuggestion?.unsupportedClaimCount == 0)
        #expect(appState.currentSuggestion?.contextSnapshotID == snapshotID)
    }

    @Test
    func generationIdentityRejectsAContextSnapshotMismatch() {
        let old = GenerationIdentity(
            acceptedQuestionID: "question",
            generationID: "generation",
            sessionID: "session",
            questionText: "Why are you a fit?",
            promptPrimaryQuestion: "Why are you a fit?",
            contextSnapshotID: "snapshot-a"
        )
        let current = GenerationIdentity(
            acceptedQuestionID: "question",
            generationID: "generation",
            sessionID: "session",
            questionText: "Why are you a fit?",
            promptPrimaryQuestion: "Why are you a fit?",
            contextSnapshotID: "snapshot-b"
        )

        #expect(old.mismatchReason(comparedTo: current) == "context_snapshot_id_mismatch")
    }

    @Test
    func generationExecutionContextCarriesTheImmutableProfileSnapshot() {
        let profile = SyntheticContextFixtures.backendProfile()
        let opportunity = SyntheticContextFixtures.backendOpportunity()
        let snapshot = InterviewContextSnapshot(
            id: "execution-snapshot",
            sessionID: "execution-session",
            candidateProfileID: profile.id,
            candidateProfileVersion: profile.version,
            opportunityContextID: opportunity.id,
            opportunityContextVersion: opportunity.version,
            domainProfileID: InterviewDomainID.softwareEngineering.rawValue,
            candidateEvidence: profile.allEvidence,
            opportunityEvidence: opportunity.allEvidence,
            createdAt: Date()
        )
        let session = InterviewSession(
            id: snapshot.sessionID,
            title: "Execution",
            company: nil,
            role: nil,
            startedAt: Date(),
            endedAt: nil,
            mode: .mock,
            createdAt: Date(),
            contextSnapshotID: snapshot.id
        )
        let question = DetectedQuestion(
            id: "execution-question",
            sessionID: session.id,
            transcriptSegmentID: nil,
            questionText: "How does your experience prepare you for this role?",
            intent: .companyFit,
            answerStrategy: .directAnswer,
            confidence: 0.9,
            shouldTrigger: true,
            questionComplete: true,
            modelName: "test",
            promptVersion: "test",
            createdAt: Date()
        )
        let retrieved = DynamicInterviewContextEngine().retrieveContext(question: question.questionText, snapshot: snapshot)
        let execution = GenerationExecutionContext.make(
            session: session,
            question: question,
            generationID: "execution-generation",
            triggerPath: .manualGenerate,
            provider: nil,
            retrievedContext: retrieved.context,
            transcriptSnapshot: question.questionText,
            cvSummary: "",
            jdSummary: "",
            startedAt: Date(),
            source: nil,
            speaker: nil,
            stage: .firstAnswer,
            interviewContextSnapshot: snapshot
        )

        #expect(execution.contextSnapshotID == snapshot.id)
        #expect(execution.identity.contextSnapshotID == snapshot.id)
        #expect(execution.promptSnapshot.contextSnapshotID == snapshot.id)
        #expect(execution.promptSnapshot.candidateProfileID == profile.id)
        #expect(execution.promptSnapshot.opportunityContextID == opportunity.id)
        #expect(!execution.promptSnapshot.candidateEvidenceIDs.isEmpty)
        #expect(Set(execution.promptSnapshot.candidateEvidenceIDs).isSubset(of: Set(retrieved.candidateEvidenceIDs)))
        #expect(!execution.promptSnapshot.opportunityEvidenceIDs.isEmpty)
        #expect(Set(execution.promptSnapshot.opportunityEvidenceIDs).isSubset(of: Set(retrieved.opportunityEvidenceIDs)))
    }
}

private enum SyntheticContextFixtures {
    static func evidence(
        _ statement: String,
        type: EvidenceType,
        source: String = UUID().uuidString,
        explicitness: EvidenceExplicitness = .explicit
    ) -> ProfileEvidence {
        ProfileEvidence(
            id: "evidence-\(source)",
            statement: statement,
            sourceDocumentID: "document-\(source)",
            sourceChunkID: source,
            sourceSpan: statement,
            confidence: 0.95,
            evidenceType: type,
            explicitness: explicitness
        )
    }

    static func roboticsProfile() -> CandidateProfile {
        CandidateProfile(
            id: "robotics-profile",
            displayName: "Synthetic Robotics Candidate",
            sourceDocumentIDs: ["robotics-resume"],
            education: [evidence("Completed degrees in computer science and robotics", type: .education, source: "robotics-education")],
            experience: [evidence("Integrated robot perception and control through ROS2", type: .experience, source: "robotics-experience")],
            projects: [evidence("Built a language-guided grasping project with geometric reranking", type: .project, source: "robotics-project")],
            skills: [evidence("Uses ROS2 for robot-system integration", type: .skill, source: "robotics-skill")],
            publications: [],
            achievements: [],
            declaredGaps: [evidence("Tactile sensing experience is reading-based rather than hands-on", type: .declaredGap, source: "robotics-gap")],
            goals: [evidence("Develop tactile tool-manipulation research", type: .goal, source: "robotics-goal")],
            generatedSummary: nil,
            version: 1,
            updatedAt: Date(timeIntervalSince1970: 1)
        )
    }

    static func backendProfile() -> CandidateProfile {
        CandidateProfile(
            id: "backend-profile",
            displayName: "Synthetic Backend Candidate",
            sourceDocumentIDs: ["backend-resume"],
            education: [],
            experience: [evidence("Built distributed Java and Kotlin microservices using PostgreSQL and Kafka", type: .experience, source: "backend-experience")],
            projects: [evidence("Reduced API latency by redesigning a distributed microservice data path", type: .project, source: "backend-project")],
            skills: [
                evidence("Operates services with Kafka and Kubernetes", type: .skill, source: "backend-skill"),
                evidence("Designs reliable distributed APIs", type: .skill, source: "backend-inferred", explicitness: .inferred)
            ],
            publications: [],
            achievements: [],
            declaredGaps: [evidence("No robotics experience is declared", type: .declaredGap, source: "backend-gap")],
            goals: [],
            generatedSummary: nil,
            version: 1,
            updatedAt: Date(timeIntervalSince1970: 2)
        )
    }

    static func dataScienceProfile() -> CandidateProfile {
        CandidateProfile(
            id: "data-profile",
            displayName: "Synthetic Data Candidate",
            sourceDocumentIDs: ["data-resume"],
            education: [],
            experience: [evidence("Designed forecasting experiments in Python and communicated results to stakeholders", type: .experience, source: "data-experience")],
            projects: [evidence("Built a forecasting model with production monitoring and drift checks", type: .project, source: "data-project")],
            skills: [evidence("Uses experiment design and model monitoring", type: .skill, source: "data-skill")],
            publications: [],
            achievements: [],
            declaredGaps: [evidence("No robot manipulation work is declared", type: .declaredGap, source: "data-gap")],
            goals: [],
            generatedSummary: nil,
            version: 1,
            updatedAt: Date(timeIntervalSince1970: 3)
        )
    }

    static func productProfile() -> CandidateProfile {
        CandidateProfile(
            id: "product-profile",
            displayName: "Synthetic Product Candidate",
            sourceDocumentIDs: ["product-resume"],
            education: [],
            experience: [evidence("Led customer discovery and stakeholder alignment for product launches", type: .experience, source: "product-experience")],
            projects: [evidence("Resolved a roadmap conflict by using customer evidence and KPI analysis", type: .project, source: "product-project")],
            skills: [evidence("Owns roadmap prioritisation and product metrics", type: .skill, source: "product-skill")],
            publications: [],
            achievements: [],
            declaredGaps: [evidence("Does not claim software implementation ownership", type: .declaredGap, source: "product-gap")],
            goals: [],
            generatedSummary: nil,
            version: 1,
            updatedAt: Date(timeIntervalSince1970: 4)
        )
    }

    static func cybersecurityProfile() -> CandidateProfile {
        CandidateProfile(
            id: "cybersecurity-profile",
            displayName: "Synthetic Security Candidate",
            sourceDocumentIDs: ["security-resume"],
            education: [],
            experience: [evidence("Investigated security incidents and improved detection playbooks", type: .experience, source: "security-experience")],
            projects: [evidence("Correlated endpoint and identity logs during a difficult incident investigation", type: .project, source: "security-project")],
            skills: [evidence("Uses threat modelling and incident response", type: .skill, source: "security-skill")],
            publications: [],
            achievements: [],
            declaredGaps: [],
            goals: [],
            generatedSummary: nil,
            version: 1,
            updatedAt: Date(timeIntervalSince1970: 5)
        )
    }

    static func biomedicalProfile() -> CandidateProfile {
        CandidateProfile(
            id: "biomedical-profile",
            displayName: "Synthetic Biomedical Candidate",
            sourceDocumentIDs: ["biomedical-resume"],
            education: [],
            experience: [evidence("Designed reproducible biomedical experiments", type: .experience, source: "biomedical-experience")],
            projects: [evidence("Debugged assay variability by separating sample preparation and instrument effects", type: .project, source: "biomedical-project")],
            skills: [evidence("Uses statistical analysis and assay validation", type: .skill, source: "biomedical-skill")],
            publications: [],
            achievements: [],
            declaredGaps: [],
            goals: [],
            generatedSummary: nil,
            version: 1,
            updatedAt: Date(timeIntervalSince1970: 6)
        )
    }

    static func roboticsOpportunity() -> OpportunityContext {
        OpportunityContext(
            id: "robotics-opportunity",
            title: "Robotics PhD",
            organisation: "Synthetic Lab",
            opportunityType: .phdProject,
            responsibilities: [evidence("Research tactile tool manipulation", type: .responsibility, source: "robotics-responsibility")],
            requiredSkills: [evidence("Robot perception and manipulation", type: .requiredSkill, source: "robotics-required")],
            preferredSkills: [],
            researchTopics: [evidence("Tactile sensing for tool manipulation", type: .researchTopic, source: "robotics-topic")],
            evaluationCriteria: [evidence("Evidence-based research methodology", type: .evaluationCriterion, source: "robotics-evaluation")],
            sourceDocumentIDs: ["robotics-jd"],
            version: 1,
            updatedAt: Date(timeIntervalSince1970: 10)
        )
    }

    static func backendOpportunity() -> OpportunityContext {
        OpportunityContext(
            id: "backend-opportunity",
            title: "Senior Backend Engineer",
            organisation: "Synthetic Company",
            opportunityType: .job,
            responsibilities: [evidence("Build reliable distributed services", type: .responsibility, source: "backend-responsibility")],
            requiredSkills: [evidence("Kubernetes operations and API performance", type: .requiredSkill, source: "backend-required")],
            preferredSkills: [],
            researchTopics: [],
            evaluationCriteria: [evidence("System design and reliability", type: .evaluationCriterion, source: "backend-evaluation")],
            sourceDocumentIDs: ["backend-jd"],
            version: 1,
            updatedAt: Date(timeIntervalSince1970: 11)
        )
    }

    static func opportunity(id: String, title: String, requirement: String) -> OpportunityContext {
        OpportunityContext(
            id: id,
            title: title,
            organisation: "Synthetic Organisation",
            opportunityType: .job,
            responsibilities: [evidence(requirement, type: .responsibility, source: "\(id)-responsibility")],
            requiredSkills: [],
            preferredSkills: [],
            researchTopics: [],
            evaluationCriteria: [],
            sourceDocumentIDs: ["\(id)-description"],
            version: 1,
            updatedAt: Date(timeIntervalSince1970: 20)
        )
    }

    static func domain(for profileID: String) -> InterviewDomainID {
        switch profileID {
        case "robotics-profile": return .roboticsResearch
        case "backend-profile": return .softwareEngineering
        case "data-profile": return .dataScience
        case "product-profile": return .productManagement
        default: return .general
        }
    }
}
