package com.clipshare.app

import org.junit.Assert.*
import org.junit.Test

class CallbackNumbersTest {
    @Test fun rejectsServiceCodesAndIntentLikeInput() {
        listOf("*123#", "123;456", "123abc", "++123456").forEach { assertEquals("", CallbackNumbers.normalize(it)) }
        assertEquals("+12025550100", CallbackNumbers.normalize("+1 (202) 555-0100"))
    }
    @Test fun contactNamesUseExactMatchesRatherThanFirstSubstring() {
        val rows = listOf("Example Contact" to "+12025550100", "Example Contact Junior" to "+12025550101")
        assertEquals(listOf("+12025550100"), CallbackNumbers.exactMatches("  EXAMPLE  Contact ", rows))
        assertTrue(CallbackNumbers.exactMatches("Example", rows).isEmpty())
    }
    @Test fun ambiguousNumbersAreKeptForUserChoiceAndDuplicatesDoNotCauseAmbiguity() {
        val rows = listOf("Example" to "+1 (202) 555-0100", "Example" to "+12025550100", "Example" to "+12025550101")
        assertEquals(2, CallbackNumbers.exactMatches("Example", rows).size)
    }
}
