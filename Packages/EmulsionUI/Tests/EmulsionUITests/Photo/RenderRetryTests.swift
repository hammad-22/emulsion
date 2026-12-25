import Testing

@testable import EmulsionUI

struct RenderRetryTests {
    @Test func aFailedRenderIsRetriedOnceTheAppIsBack() {
        var retry = RenderRetry()
        retry.renderFailed(1, startedAt: retry.activations)
        #expect(retry.attempt == 0, "Not before the app is back, or a photo that can't render would loop")
        retry.appBecameActive()
        #expect(retry.attempt == 1)
        retry.appBecameActive()
        #expect(retry.attempt == 1)
    }

    @Test func aFailureReportedAfterTheAppIsBackIsRetriedAtOnce() {
        var retry = RenderRetry()
        let started = retry.activations
        retry.appBecameActive()
        retry.renderFailed(1, startedAt: started)
        #expect(retry.attempt == 1)
    }

    @Test func aShownPhotoIsNotRenderedAgain() {
        var retry = RenderRetry()
        retry.renderFailed(1, startedAt: retry.activations)
        retry.renderShown(2)
        retry.appBecameActive()
        #expect(retry.attempt == 0)
    }

    /// Comparing with the original, then leaving the app as the edit renders: the original can finish last.
    @Test func anOlderFrameDoesNotCancelTheRetryOfANewerRender() {
        var retry = RenderRetry()
        retry.renderFailed(2, startedAt: retry.activations)
        retry.renderShown(1)
        retry.appBecameActive()
        #expect(retry.attempt == 1)
    }

    @Test func aSupersededRenderThatFailsLateIsNotRetried() {
        var retry = RenderRetry()
        retry.renderShown(2)
        retry.renderFailed(1, startedAt: retry.activations)
        retry.appBecameActive()
        #expect(retry.attempt == 0)
    }
}
