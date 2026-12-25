import Testing

@testable import EmulsionUI

struct RenderRetryTests {
    @Test func aFailedRenderIsRetriedOnceTheAppIsBack() {
        var retry = RenderRetry()
        retry.renderFailed(startedAt: retry.activations)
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
        retry.renderFailed(startedAt: started)
        #expect(retry.attempt == 1)
    }

    @Test func aShownPhotoIsNotRenderedAgain() {
        var retry = RenderRetry()
        retry.renderFailed(startedAt: retry.activations)
        retry.renderSucceeded()
        retry.appBecameActive()
        #expect(retry.attempt == 0)
    }
}
