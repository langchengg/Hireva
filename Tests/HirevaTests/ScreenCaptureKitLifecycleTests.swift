import Foundation
import Testing
@testable import Hireva

/// Capture lifecycle/identity/retry scenarios are exercised by the actual
/// service in SystemAudioStopRetryOwnershipTests and SystemAudioNativeErrorBoundaryTests.
/// This additional contract preserves the incoming stop-error privacy check.
@Suite(.serialized)
@MainActor
struct ScreenCaptureKitLifecycleTests {
    @Test(.timeLimit(.minutes(1)))
    func publicStopFailureDoesNotExposeUnderlyingDescriptionAndRetainsRetryOwnership() async throws {
        let sensitiveDescription = "stop failed for /Users/private/interview.wav in SecretApp"
        let native = MergedPrivateStopStream(description: sensitiveDescription)
        let service = ScreenCaptureKitSystemAudioCaptureService(streamFactory: { native })
        @MainActor func cleanup() async {
            native.rejectStop = false
            let stopped = service.stopSystemAudioCapture()
            try? await service.finishStoppingSystemAudioCapture(capturedStop: stopped)
        }
        do {
            try await service.startSystemAudioCapture()
            let receipt = service.stopSystemAudioCaptureAndReturnReceipt()
            var originalCause: NSError?
            do { try await service.finishStoppingSystemAudioCapture(capturedReceipt: receipt) }
            catch { originalCause = error as NSError }
            // The retained operation keeps its actual native cause for its
            // owner; user-visible diagnostic text must contain no private data.
            #expect(originalCause?.domain == "SCStreamErrorDomain")
            #expect(originalCause?.code == 999)
            let visible = try #require(service.lastError)
            #expect(!visible.contains(sensitiveDescription))
            #expect(!visible.contains("/Users/private"))
            #expect(!visible.contains("SecretApp"))
            #expect(service.hasOwnedCaptureRuntime)
            #expect(native.running)
            #expect(native.stopCalls == 1)

            native.rejectStop = false
            let retry = service.retryStoppingSystemAudioCapture(capturedReceipt: receipt)
            #expect(retry === receipt)
            try await service.finishStoppingSystemAudioCapture(capturedReceipt: retry)
            #expect(native.stopCalls == 2)
            #expect(!native.running)
            #expect(!service.hasOwnedCaptureRuntime)
            await cleanup()
        } catch { await cleanup(); throw error }
    }
}

@MainActor
private final class MergedPrivateStopStream: SystemAudioCaptureStream {
    private let underlying: NSError
    var rejectStop = true
    private(set) var running = false
    private(set) var stopCalls = 0
    init(description: String) {
        underlying = NSError(domain: "SCStreamErrorDomain", code: 999,
            userInfo: [NSLocalizedDescriptionKey: description])
    }
    func startCapture() async throws { running = true }
    func stopCapture() async throws {
        stopCalls += 1
        if rejectStop { throw underlying }
        running = false
    }
}
