package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CompanionInboxTest {
    private val mb = 1024L * 1024

    @Test
    fun anApkTheSizeOfARelease() {
        assertTrue(CompanionInbox.fits(40 * mb, 2000 * mb))
    }

    @Test
    fun emptyOrLargerThanAnyReleaseIsNotCopied() {
        assertFalse(CompanionInbox.fits(0, 2000 * mb))
        assertFalse(CompanionInbox.fits(201 * mb, 2000 * mb))
    }

    @Test
    fun aCopyThatWouldFillTheDataPartitionIsNotMade() {
        assertFalse(CompanionInbox.fits(40 * mb, 100 * mb))
        assertTrue(CompanionInbox.fits(40 * mb, 104 * mb))
    }
}
