package `in`.abhijithvijayan.opendash

import android.content.pm.PackageInstaller
import `in`.abhijithvijayan.opendash.HelperInstallFlow.Request
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HelperInstallFlowTest {
    @Test
    fun nothingHandedOverCommitsAFreshSession() {
        assertEquals(Request.FRESH, HelperInstallFlow.request(pending = false, sessionAlive = false, hasConfirm = false, sinceCommitMs = 0))
    }

    @Test
    fun aSessionThatEndedUnheardIsReplaced() {
        assertEquals(Request.FRESH, HelperInstallFlow.request(pending = true, sessionAlive = false, hasConfirm = true, sinceCommitMs = 60_000))
    }

    /// The scooter, 2026-12-05: the confirmation hid behind OpenDash and
    /// some 40 taps on Install answered false at once, silently.
    @Test
    fun aStandingSessionWithItsConfirmationBringsItBack() {
        for (since in listOf(0L, 60_000L, 3_600_000L)) {
            assertEquals(Request.REOPEN, HelperInstallFlow.request(pending = true, sessionAlive = true, hasConfirm = true, sinceCommitMs = since))
        }
    }

    @Test
    fun justCommittedWaitsForItsConfirmation() {
        assertEquals(Request.JOIN, HelperInstallFlow.request(pending = true, sessionAlive = true, hasConfirm = false, sinceCommitMs = 200))
    }

    @Test
    fun noConfirmationLongAfterTheCommitStartsAgain() {
        assertEquals(
            Request.RESTART,
            HelperInstallFlow.request(pending = true, sessionAlive = true, hasConfirm = false, sinceCommitMs = HelperInstallFlow.CONFIRM_WAIT_MS),
        )
    }

    @Test
    fun theConfirmationInFrontKeepsTheCallWaiting() {
        assertFalse(HelperInstallFlow.settle(waiting = true, frontForMs = -1, waitedMs = HelperInstallFlow.TIMEOUT_MS - 1))
    }

    @Test
    fun backOnOpenDashWithoutAnAnswerEndsTheCall() {
        assertFalse(HelperInstallFlow.settle(waiting = true, frontForMs = HelperInstallFlow.SETTLE_MS - 1, waitedMs = 60_000))
        assertTrue(HelperInstallFlow.settle(waiting = true, frontForMs = HelperInstallFlow.SETTLE_MS, waitedMs = 60_000))
    }

    @Test
    fun noCallWaitsLongerThanTheTimeout() {
        assertTrue(HelperInstallFlow.settle(waiting = true, frontForMs = -1, waitedMs = HelperInstallFlow.TIMEOUT_MS))
    }

    @Test
    fun nothingEndsWhenNoCallWaits() {
        assertFalse(HelperInstallFlow.settle(waiting = false, frontForMs = 3_600_000, waitedMs = 3_600_000))
    }

    @Test
    fun installerStatusesForDart() {
        assertEquals(HelperInstallFlow.INSTALLED, HelperInstallFlow.result(PackageInstaller.STATUS_SUCCESS))
        assertEquals(HelperInstallFlow.CANCELLED, HelperInstallFlow.result(PackageInstaller.STATUS_FAILURE_ABORTED))
        assertEquals(HelperInstallFlow.REFUSED, HelperInstallFlow.result(PackageInstaller.STATUS_FAILURE_CONFLICT))
    }
}
