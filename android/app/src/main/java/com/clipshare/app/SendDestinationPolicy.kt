package com.clipshare.app

/** Explicitly target even the admin itself, so it cannot interpret a direct send as a group broadcast. */
internal fun directDestination(peerId: String, requestedTarget: String): String = requestedTarget.ifBlank { peerId }
