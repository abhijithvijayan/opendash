package `in`.abhijithvijayan.opendash.helper

import `in`.abhijithvijayan.opendash.helper.Rules.Body
import `in`.abhijithvijayan.opendash.helper.Rules.Button
import `in`.abhijithvijayan.opendash.helper.Rules.Cause
import `in`.abhijithvijayan.opendash.helper.Rules.Shown
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RulesTest {
    private val settings = "com.android.settings"
    private val carplay = "com.shihab.diplay"

    private fun alive(front: String? = settings) = Rules.Inputs(
        front = front, keyguard = false, idleMs = 0, portrait = false, lockSettled = false,
        linked = true, goneMs = 0, installed = true, home = true, failedOpens = 0, cardClosed = false,
        projection = setOf(carplay),
    )

    private fun gone(front: String? = settings, goneMs: Long = 60_000) = alive(front).copy(linked = false, goneMs = goneMs)

    private fun row(i: Rules.Inputs) = Rules.decide(i).shown as Shown.Row

    @Test
    fun parkedOverAnAppGetsDashboardAndBack() {
        val r = row(alive())
        assertEquals(Body.NONE, r.body)
        assertEquals(listOf(Button.DASHBOARD, Button.BACK), r.buttons)
        assertFalse(r.tucked)
    }

    @Test
    fun everyAppGetsTheAppsKeyAtAStop() {
        assertEquals(listOf(Button.DASHBOARD, Button.BACK, Button.APPS), row(alive(carplay).copy(islandShowing = true)).buttons)
        assertEquals(listOf(Button.DASHBOARD), row(alive(carplay).copy(islandShowing = true, moving = true)).buttons)
        assertEquals(
            listOf(Button.DASHBOARD, Button.BACK, Button.APPS),
            row(handed(settings).copy(islandGhost = true)).buttons,
        )
        assertEquals("the same Apps key over a ride app", listOf(Button.DASHBOARD, Button.BACK, Button.APPS), row(handed()).buttons)
        assertFalse(Button.APPS in row(alive()).buttons)
        assertFalse(Button.APPS in row(handed().copy(moving = true)).buttons)
        assertFalse(Button.APPS in row(handed(settings).copy(islandGhost = true, moving = true)).buttons)
    }

    @Test
    fun theAppsKeyFollowsTheModelWhoeverDrawsTheIsland() {
        // OpenDash draws a ghost itself (the helper has no model yet): its
        // window places nothing, so only island_up says a model is up.
        assertEquals(listOf(Button.DASHBOARD, Button.BACK, Button.APPS), row(alive(settings).copy(islandUp = true)).buttons)
        assertEquals(listOf(Button.DASHBOARD, Button.BACK, Button.APPS), row(alive(carplay).copy(islandUp = true)).buttons)
        assertFalse("not on the move", Button.APPS in row(alive(settings).copy(islandUp = true, moving = true)).buttons)
        assertFalse("no model, no Apps", Button.APPS in row(alive(settings)).buttons)
        // The helper draws it: a ghost and a body alike.
        assertEquals(row(handed(settings).copy(islandGhost = true)).buttons, row(alive(settings).copy(islandUp = true)).buttons)
        assertEquals(row(handed(carplay)).buttons, row(alive(carplay).copy(islandUp = true)).buttons)
    }

    @Test
    fun theAppsKeyKeepsTheIdOpenDashHeardAsMore() {
        assertEquals("more", Rules.APPS_TAP)
    }

    @Test
    fun movingDropsBack() {
        assertEquals(listOf(Button.DASHBOARD), row(alive(carplay).copy(moving = true)).buttons)
    }

    @Test
    fun theRowSitsUnderTheIslandWhenItShows() {
        assertTrue(row(alive(carplay).copy(islandShowing = true)).underIsland)
        assertFalse(row(alive(carplay)).underIsland)
    }

    @Test
    fun nothingOverOpenDashTheHelperTheKeyguardOrWhileLocked() {
        assertEquals(Shown.Nothing, Rules.decide(alive(HelperContract.OPENDASH)).shown)
        assertEquals(Shown.Nothing, Rules.decide(alive(HelperContract.HELPER)).shown)
        assertEquals(Shown.Nothing, Rules.decide(alive().copy(keyguard = true)).shown)
        assertEquals(Shown.Nothing, Rules.decide(alive().copy(locked = true)).shown)
        assertEquals(Shown.Nothing, Rules.decide(alive().copy(ownFront = true)).shown)
        assertEquals(Shown.Nothing, Rules.decide(alive(null)).shown)
    }

    @Test
    fun neverOverOpenDashWhileAndroidSaysItIsInFrontLinkedOrNot() {
        assertEquals(Shown.Nothing, Rules.decide(gone(HelperContract.OPENDASH, goneMs = 60_000)).shown)
        assertEquals(Shown.Nothing, Rules.decide(gone(HelperContract.OPENDASH).copy(update = Rules.Update.RUNNING)).shown)
    }

    @Test
    fun anOpenDashTooOldToLinkGetsNothingAtAllNotEvenTheLock() {
        val old = gone().copy(openDashKnowsHelper = false)
        assertEquals(Rules.Out(Shown.Nothing, landscapeLock = false), Rules.decide(old))
    }

    @Test
    fun aCriticalAlertHoldsTheIslandAlone() {
        assertEquals(Shown.Nothing, Rules.decide(alive(carplay).copy(islandShowing = true, attention = true)).shown)
    }

    @Test
    fun theRowStepsAsideWhileTheIslandIsCarriedAndComesBackWhenItLands() {
        val carried = alive(carplay).copy(islandShowing = true, islandMoving = true)
        assertEquals(Shown.Nothing, Rules.decide(carried).shown)
        assertTrue(Rules.decide(carried).landscapeLock)
        assertTrue(row(carried.copy(islandMoving = false)).underIsland)
    }

    @Test
    fun theStockDashboardGetsOnlyTheWayBackUnlessTheRiderChoseIt() {
        assertEquals(listOf(Button.DASHBOARD), row(alive(HelperContract.STOCK)).buttons)
        assertEquals(Shown.Nothing, Rules.decide(alive(HelperContract.STOCK).copy(stockChosen = true)).shown)
        assertEquals(Shown.Nothing, Rules.decide(gone(HelperContract.STOCK)).shown)
    }

    @Test
    fun rotateOnlyWhenTheLockHasHadItsChance() {
        assertFalse(Button.ROTATE in row(alive().copy(portrait = true)).buttons)
        assertTrue(Button.ROTATE in row(alive().copy(portrait = true, lockSettled = true)).buttons)
    }

    @Test
    fun landscapeIsLockedOverEveryOtherAppButNotOursOrStock() {
        assertTrue(Rules.decide(alive()).landscapeLock)
        assertTrue(Rules.decide(gone()).landscapeLock)
        assertFalse(Rules.decide(alive(HelperContract.OPENDASH)).landscapeLock)
        assertFalse(Rules.decide(alive(HelperContract.STOCK)).landscapeLock)
        assertFalse(Rules.decide(alive().copy(keyguard = true)).landscapeLock)
    }

    @Test
    fun navigationTucksAfterFiveQuietSecondsWhenStopped() {
        val video = alive()
        assertFalse(row(video.copy(idleMs = 4_999)).tucked)
        assertTrue(row(video.copy(idleMs = 5_000)).tucked)
        assertFalse(row(video.copy(idleMs = 60_000, moving = true)).tucked)
        assertFalse("the island stays over a video, so its row does", row(video.copy(idleMs = 60_000, islandShowing = true)).tucked)
    }

    @Test
    fun goneFirstSaysRestarting() {
        val r = row(gone(goneMs = 3_000))
        assertEquals(Body.RESTARTING, r.body)
        assertEquals(listOf(Button.DASHBOARD), r.buttons)
    }

    @Test
    fun forceStoppedGoesStraightToTheCard() {
        assertEquals(Shown.Card(Cause.STOPPED, stockFirst = false), Rules.decide(gone(goneMs = 3_000).copy(forceStopped = true)).shown)
    }

    @Test
    fun stillGoneOverSettingsIsTheCard() {
        assertEquals(Shown.Card(Cause.STOPPED, stockFirst = false), Rules.decide(gone(goneMs = 10_000)).shown)
    }

    @Test
    fun stillGoneOverAProjectionAppOrJustAfterRidingStaysSmall() {
        for (i in listOf(gone(carplay), gone().copy(sinceMovingMs = 30_000))) {
            val r = row(i)
            assertEquals(Body.STOPPED, r.body)
            assertEquals(listOf(Button.OPEN_DASHBOARD, Button.STOCK_DASHBOARD), r.buttons)
        }
    }

    @Test
    fun aClosedCardShrinksBackToTheRow() {
        assertEquals(Body.STOPPED, row(gone().copy(cardClosed = true)).body)
    }

    @Test
    fun aDashboardThatKeepsFailingPutsStockFirst() {
        assertEquals(Shown.Card(Cause.STOPPED, stockFirst = true), Rules.decide(gone().copy(failedOpens = 3)).shown)
        assertEquals(listOf(Button.STOCK_DASHBOARD, Button.OPEN_DASHBOARD), row(gone(carplay).copy(failedOpens = 3)).buttons)
    }

    @Test
    fun notInstalledOffersOnlyStock() {
        // A row, not a card over the app in front: nothing on a card fixes it.
        for (front in listOf(settings, carplay)) {
            val r = row(gone(front, goneMs = 0).copy(installed = false))
            assertEquals(Cause.NOT_INSTALLED, r.cause)
            assertEquals(listOf(Button.STOCK_DASHBOARD), r.buttons)
        }
    }

    @Test
    fun notHomeLeadsWithOpeningTheDashboardAndSkipsTheRestartWait() {
        assertEquals(Shown.Card(Cause.NOT_HOME, stockFirst = false), Rules.decide(gone(goneMs = 0).copy(home = false)).shown)
    }

    @Test
    fun anUpdateSaysUpdatingNotStoppedFromTheFirstSecond() {
        val updating = gone(goneMs = 0).copy(update = Rules.Update.RUNNING)
        assertEquals(Shown.Card(Cause.UPDATING, stockFirst = false), Rules.decide(updating).shown)
        // Even with OpenDash briefly missing or not home mid-install.
        assertEquals(Shown.Card(Cause.UPDATING, stockFirst = false), Rules.decide(updating.copy(installed = false, home = false)).shown)
        val r = row(gone(carplay, goneMs = 0).copy(update = Rules.Update.RUNNING))
        assertEquals(Body.UPDATING, r.body)
        assertEquals(listOf(Button.STOCK_DASHBOARD), r.buttons)
    }

    @Test
    fun anUpdateThatDidNotFinishOffersTheOldDashboardAndStock() {
        assertEquals(Shown.Card(Cause.UPDATE_FAILED, stockFirst = false), Rules.decide(gone(goneMs = 0).copy(update = Rules.Update.FAILED)).shown)
        assertEquals(Cause.NOT_INSTALLED, row(gone(goneMs = 0).copy(update = Rules.Update.FAILED, installed = false)).cause)
    }

    @Test
    fun anUpdateWhileOpenDashIsStillUpChangesNothing() {
        assertEquals(listOf(Button.DASHBOARD, Button.BACK), row(alive().copy(update = Rules.Update.RUNNING)).buttons)
    }

    @Test
    fun aRiderWhoChoseStockIsNotToldTheDashboardIsntHome() {
        assertEquals(Shown.Card(Cause.STOPPED, stockFirst = false), Rules.decide(gone().copy(home = false, stockChosen = true)).shown)
    }

    // --- The island the helper draws (contract ISLAND_SINCE) ---------------

    private fun handed(front: String? = carplay) = alive(front).copy(islandModel = true)

    @Test fun `with the sheet up and touched the helper shows neither island nor row`() =
        assertEquals(Shown.Nothing, Rules.decide(handed().copy(islandSheet = true, islandSheetSeen = true)).shown)

    @Test fun `the island and row come back when the sheet goes`() =
        assertTrue(Rules.decide(handed().copy(islandSheet = false)).shown is Shown.Row)

    @Test fun `coach marks follow the row, never a tucked or stale one`() {
        assertFalse((Rules.decide(handed().copy(guide = true, islandTucked = true)).shown as Shown.Row).guide)
        assertFalse((Rules.decide(handed().copy(guide = true, silentMs = 60_000)).shown as Shown.Row).guide)
    }

    @Test fun `no guide while moving or locked`() {
        assertFalse((Rules.decide(handed().copy(guide = true, moving = true)).shown as Shown.Row).guide)
        assertEquals(Shown.Nothing, Rules.decide(handed().copy(guide = true, locked = true)).shown)
        assertTrue((Rules.decide(handed().copy(guide = true)).shown as Shown.Row).guide)
    }

    @Test
    fun aHandedOverIslandIsDrawnWithItsRowAsOneObject() {
        val r = row(handed())
        assertTrue(r.island)
        assertTrue(r.underIsland)
        assertFalse(r.islandStale)
        assertEquals(listOf(Button.DASHBOARD, Button.BACK, Button.APPS), r.buttons)
    }

    @Test
    fun overAndroidsOwnScreensTheRowAloneIsTheObjectAndStillDrags() {
        // Dart's ghost: no island body, the row is the way back; it stays in
        // the island's window so it drags and snaps (it could not, alone).
        val r = row(handed(settings).copy(islandGhost = true))
        assertTrue(r.island)
        assertFalse(r.underIsland)
        assertEquals(listOf(Button.DASHBOARD, Button.BACK, Button.APPS), r.buttons)
    }

    @Test
    fun aHeldIslandIsDrawnWithoutItsRow() {
        val r = row(handed().copy(attention = true))
        assertTrue(r.island)
        assertEquals(emptyList<Button>(), r.buttons)
        // A ghost has nothing to hold.
        assertEquals(Shown.Nothing, Rules.decide(handed(settings).copy(islandGhost = true, attention = true)).shown)
    }

    @Test
    fun theRowTravelsWithTheHelpersIslandInsteadOfSteppingAside() {
        val r = row(handed().copy(islandShowing = true, islandMoving = true))
        assertTrue(r.island)
        assertEquals(listOf(Button.DASHBOARD, Button.BACK, Button.APPS), r.buttons)
    }

    @Test
    fun movingTheIslandStaysWithOnlyTheWayBack() {
        val r = row(handed().copy(moving = true))
        assertTrue(r.island)
        assertEquals(listOf(Button.DASHBOARD), r.buttons)
    }

    @Test
    fun onTheMoveAnIslandThatOffersDashboardNeedsNoRowUnderIt() {
        val r = row(handed().copy(moving = true, islandOffersDashboard = true))
        assertTrue(r.island)
        assertEquals(emptyList<Button>(), r.buttons)
        // A quiet OpenDash's island may not answer a tap: the row stays.
        assertEquals(listOf(Button.DASHBOARD), row(handed().copy(moving = true, islandOffersDashboard = true, silentMs = Rules.ISLAND_STALE_MS + 1)).buttons)
        // Parked, the row is the way back as ever.
        assertEquals(listOf(Button.DASHBOARD, Button.BACK, Button.APPS), row(handed().copy(islandOffersDashboard = true)).buttons)
        // OpenDash's own island (not handed over) keeps the row's Dashboard.
        assertEquals(listOf(Button.DASHBOARD), row(alive(carplay).copy(islandShowing = true, moving = true, islandOffersDashboard = true)).buttons)
    }

    @Test
    fun aQuietDashboardsIslandShowsNoNumbers() {
        assertFalse(row(handed().copy(silentMs = Rules.ISLAND_STALE_MS)).islandStale)
        assertTrue(row(handed().copy(silentMs = Rules.ISLAND_STALE_MS + 1)).islandStale)
        // Pings every few seconds keep it live.
        assertTrue(Rules.ISLAND_STALE_MS > HelperContract.PING_MS)
    }

    @Test
    fun aDeadOrHungDashboardsIslandIsDroppedForTheRecoveryRow() {
        val r = row(gone(carplay, goneMs = 3_000).copy(islandModel = true))
        assertFalse(r.island)
        assertEquals(Body.RESTARTING, r.body)
    }

    @Test
    fun theHandedOverIslandIsNeverDrawnLockedOverOpenDashOrTheKeyguard() {
        assertEquals(Shown.Nothing, Rules.decide(handed().copy(locked = true)).shown)
        assertEquals(Shown.Nothing, Rules.decide(handed().copy(ownFront = true)).shown)
        assertEquals(Shown.Nothing, Rules.decide(handed(HelperContract.OPENDASH)).shown)
        assertEquals(Shown.Nothing, Rules.decide(handed().copy(keyguard = true)).shown)
        assertEquals(Shown.Nothing, Rules.decide(handed().copy(openDashKnowsHelper = false)).shown)
    }

    @Test
    fun overTheStockDashboardTheRowCarriesAnyLockCountdownAbove() {
        val ghost = row(handed(HelperContract.STOCK).copy(islandGhost = true))
        assertTrue(ghost.island)
        assertFalse(ghost.underIsland)
        assertEquals(listOf(Button.DASHBOARD), ghost.buttons)
        assertTrue(row(handed(HelperContract.STOCK)).underIsland)
    }

    @Test
    fun aTuckedRowLeavesTheIslandsWindow() {
        val video = handed(settings).copy(islandGhost = true, idleMs = 60_000)
        val r = row(video)
        assertTrue(r.tucked)
        assertFalse(r.island)
        // With an island body it never tucks.
        assertFalse(row(video.copy(islandGhost = false)).tucked)
    }

    @Test
    fun dashboardModelOwnsItsIdleTimerAndItsTabHasNoExtraRow() {
        val i = handed(settings).copy(islandManagesTuck = true, islandGhost = true, idleMs = 60_000)
        assertFalse(row(i).tucked)
        val tab = row(i.copy(islandGhost = false, islandTucked = true))
        assertTrue(tab.island)
        assertTrue(tab.buttons.isEmpty())
    }

    @Test
    fun anOlderOpenDashKeepsTheRowUnderItsOwnIsland() {
        val r = row(alive(carplay).copy(islandShowing = true))
        assertFalse(r.island)
        assertTrue(r.underIsland)
    }

    @Test
    fun onlyOpenDashsActivityPutsItInFront() {
        assertTrue(Rules.cameToFront(HelperContract.OPENDASH, HelperContract.OPENDASH_ACTIVITY))
        assertFalse("Flutter's route announcement while covered", Rules.cameToFront(HelperContract.OPENDASH, "android.widget.FrameLayout"))
        assertFalse(Rules.cameToFront(HelperContract.OPENDASH, null))
        assertTrue(Rules.cameToFront(settings, "com.android.settings.SubSettings"))
        assertTrue(Rules.cameToFront(carplay, null))
    }

    @Test
    fun theRowStepsAsideWhileTheIslandSaysItIsTuckingAway() {
        val i = handed().copy(islandModel = true, islandGhost = false)
        assertEquals(listOf(Button.DASHBOARD, Button.BACK, Button.APPS), (Rules.decide(i).shown as Shown.Row).buttons)
        val warning = Rules.decide(i.copy(islandTucking = true)).shown as Shown.Row
        assertEquals(emptyList<Button>(), warning.buttons)
        assertTrue(warning.island)
        assertTrue("the island stays where it is", warning.underIsland)
        val ghost = Rules.decide(i.copy(islandGhost = true, islandTucking = true)).shown as Shown.Row
        assertEquals("a ghost island draws nothing: the row is the way back", 3, ghost.buttons.size)
    }

    @Test
    fun aSheetNobodyTouchedKeepsTheWayBackUntilItIsSeen() {
        // Android hides app overlays over some of its pages without a word:
        // until a finger lands on the sheet, the row stays (audit 2026-12-12 I3).
        val i = handed().copy(islandSheet = true)
        val back = Rules.decide(i).shown as Shown.Row
        assertEquals(listOf(Button.DASHBOARD, Button.BACK), back.buttons)
        assertFalse("the sheet is already up: no Apps key over it", back.buttons.contains(Button.APPS))
        assertEquals("a touched sheet is on screen", Shown.Nothing, Rules.decide(i.copy(islandSheetSeen = true)).shown)
    }

    @Test
    fun anOwnFrontAndroidContradictsIsStalePastTheTrustWindow() {
        // The Apps sheet's lent engine said "in front" with the app already
        // named before it: nothing newer was ever named, and the helper drew
        // nothing for as long as that lasted (audit 2026-12-12 I5).
        val i = alive().copy(ownFront = true, otherFrontMs = 0)
        assertEquals("an older OpenDash says nothing of the top", Shown.Nothing, Rules.decide(i).shown)
        assertEquals("a moment off the top: a window passing", Shown.Nothing, Rules.decide(i.copy(notTopMs = 2_000)).shown)
        val back = Rules.decide(i.copy(notTopMs = Rules.OWN_FRONT_TRUST_MS)).shown as Shown.Row
        assertTrue(back.buttons.contains(Button.DASHBOARD))
        assertEquals("Android's top word still wins", Shown.Nothing, Rules.decide(i.copy(notTopMs = 60_000, openDashTop = true)).shown)
    }

    @Test
    fun openDashsOwnFrontStandsAMomentThenAndroidsWordWins() {
        val i = alive().copy(ownFront = true)
        assertEquals("OpenDash's word is the newer one", Shown.Nothing, Rules.decide(i).shown)
        assertEquals("a window passing over it", Shown.Nothing, Rules.decide(i.copy(otherFrontMs = 2_000)).shown)
        val back = Rules.decide(i.copy(otherFrontMs = Rules.OWN_FRONT_TRUST_MS)).shown as Shown.Row
        assertTrue("another app for 3 s: the way back is drawn", back.buttons.contains(Button.DASHBOARD))
    }

    @Test
    fun nothingWhileAndroidHasOpenDashOnTopWhateverItLastNamed() {
        // Back to the dashboard without Android naming its activity (api33
        // and api29, 2026-12-07): the last app named stays, long after.
        val stale = alive().copy(ownFront = true, otherFrontMs = 60_000)
        assertTrue("without the top word, Android's naming wins", Rules.decide(stale).shown is Shown.Row)
        assertEquals(Shown.Nothing, Rules.decide(stale.copy(openDashTop = true)).shown)
        assertEquals("Android's word stands alone", Shown.Nothing, Rules.decide(alive().copy(openDashTop = true)).shown)
        assertEquals(Shown.Nothing, Rules.decide(handed().copy(openDashTop = true)).shown)
    }

    @Test
    fun openDashsOwnStampOutweighsAnOlderNaming() {
        assertEquals("OpenDash came forward after Android last named an app", 0L, Rules.otherFrontMs(now = 10_000, frontAt = 5_000, ownSince = 6_000))
        assertEquals(3_000L, Rules.otherFrontMs(now = 10_000, frontAt = 7_000, ownSince = 6_000))
        assertEquals("never stamped", 4_000L, Rules.otherFrontMs(now = 10_000, frontAt = 6_000, ownSince = 0))
        assertEquals("nothing named yet", 0L, Rules.otherFrontMs(now = 10_000, frontAt = 0, ownSince = 0))
    }

    @Test
    fun atBootNothingIsDrawnUntilOpenDashLinksOrNinetySecondsPass() {
        val boot = gone(carplay, goneMs = 1_000).copy(front = "com.android.settings", linkedSinceBoot = false, sinceBootMs = 30_000)
        assertEquals(Shown.Nothing, Rules.decide(boot).shown)
        assertTrue("OpenDash never came up: the way back after the grace", Rules.decide(boot.copy(sinceBootMs = Rules.BOOT_GRACE_MS)).shown != Shown.Nothing)
        assertTrue("once linked, a later death is shown at once", Rules.decide(boot.copy(linkedSinceBoot = true)).shown != Shown.Nothing)
    }
}
