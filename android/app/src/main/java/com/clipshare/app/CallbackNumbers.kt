package com.clipshare.app

import java.text.Normalizer
import java.util.Locale

internal object CallbackNumbers {
    fun normalize(raw: String): String {
        val value = raw.trim().removePrefix("tel:")
        if (value.any { !it.isDigit() && it !in "+ -()." }) return ""
        val number = value.filter { it.isDigit() || it == '+' }
        if (!number.matches(Regex("\\+?[0-9]{3,15}"))) return ""
        return number
    }

    fun contactName(raw: String): String = Normalizer.normalize(raw.trim(), Normalizer.Form.NFKC)
        .lowercase(Locale.ROOT).replace(Regex("\\s+"), " ")

    fun exactMatches(name: String, contacts: List<Pair<String, String>>): List<String> = contacts
        .filter { contactName(it.first) == contactName(name) }
        .map { normalize(it.second) }.filter { it.isNotEmpty() }.distinct()
}
