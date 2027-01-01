package com.clipshare.app

import org.junit.Assert.assertEquals
import org.junit.Test

class SendDestinationPolicyTest {
    @Test fun selectedAdminRemainsTheOnlyRecipient() { assertEquals("admin", directDestination("admin", "")) }
    @Test fun explicitSiblingUsesAdminRelayWithoutBroadcast() { assertEquals("sibling", directDestination("admin", "sibling")) }
}
