package com.clipshare.app

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

data class SendProgress(val id: String, val name: String, val target: String, val status: String, val bytes: Long = 0, val total: Long = -1)
object SendProgressStore {
    private val state = MutableStateFlow<List<SendProgress>>(emptyList())
    val items = state.asStateFlow()
    @Synchronized fun update(item: SendProgress) {
        state.value = (listOf(item) + state.value.filterNot { it.id == item.id }).take(12)
    }
}
