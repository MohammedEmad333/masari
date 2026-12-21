package com.example.moodle_reminder

import java.util.Locale

internal sealed interface DictationLanguage {
    data class Listen(val locale: Locale) : DictationLanguage
    data class Offer(val locale: Locale) : DictationLanguage
    data object Missing : DictationLanguage
    data object AlternativeNotReady : DictationLanguage
}

private fun speechLocale(tag: String): Locale? {
    if (tag.length !in 2..64 || !tag.matches(Regex("[A-Za-z0-9]+(?:-[A-Za-z0-9]+)*"))) return null
    val locale = runCatching { Locale.Builder().setLanguageTag(tag).build() }.getOrNull()
    return locale?.takeIf { it.language.isNotEmpty() }
}

internal fun dictationLanguage(
    requested: Locale,
    deviceLocales: List<Locale>,
    installedTags: List<String>?,
    offeredTag: String? = null,
    knownMissingTags: List<String> = emptyList(),
): DictationLanguage {
    val installed = installedTags.orEmpty().mapNotNull(::speechLocale).distinct()
    val sameLanguageDevice = deviceLocales.filter { it.language == requested.language }
    val preferred = (sameLanguageDevice + requested).distinct()
    if (offeredTag != null) {
        // A user-approved alternative must still be listed as installed now.
        val chosen = speechLocale(offeredTag)
        return installed.firstOrNull { it == chosen }?.let(DictationLanguage::Listen)
            ?: DictationLanguage.AlternativeNotReady
    }
    for (locale in preferred) {
        installed.firstOrNull { it == locale }?.let { return DictationLanguage.Listen(it) }
    }
    installed.firstOrNull { it.language == requested.language }?.let { return DictationLanguage.Listen(it) }
    for (locale in deviceLocales) {
        installed.firstOrNull { it == locale }?.let { return DictationLanguage.Offer(it) }
        installed.firstOrNull { it.language == locale.language }?.let { return DictationLanguage.Offer(it) }
    }
    installed.firstOrNull()?.let { return DictationLanguage.Offer(it) }
    if (knownMissingTags.mapNotNull(::speechLocale).any { it.language == requested.language }) {
        return DictationLanguage.Missing
    }
    // An empty or unsupported query is not proof recognition will fail.
    return DictationLanguage.Listen(preferred.first())
}

/** Main-thread gate: the deadline and service callback can resolve the probe only once. */
internal class DictationSupportProbe(private val isCurrent: () -> Boolean) {
    private var finished = false

    fun tryComplete(): Boolean {
        if (finished || !isCurrent()) return false
        finished = true
        return true
    }
}
