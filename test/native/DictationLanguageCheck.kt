package com.example.moodle_reminder

import java.util.Locale

// Run as a JVM main with DictationLanguage.kt. No Android services are needed.
fun main() {
    val english = Locale.ENGLISH
    val arabic = Locale.forLanguageTag("ar")
    val uk = Locale.UK
    val us = Locale.US
    val fr = Locale.FRANCE
    val eg = Locale.forLanguageTag("ar-EG")
    check(dictationLanguage(english, listOf(uk), listOf("en-US", "en-GB")) == DictationLanguage.Listen(uk))
    check(dictationLanguage(english, listOf(fr), listOf("en-US", "fr-FR")) == DictationLanguage.Listen(us))
    check(dictationLanguage(arabic, listOf(uk), listOf("en-GB", "ar-EG")) == DictationLanguage.Listen(eg))
    check(dictationLanguage(english, listOf(uk), listOf("en", "en-US")) == DictationLanguage.Listen(english))
    check(dictationLanguage(arabic, listOf(uk), listOf("fr-FR", "en-GB")) == DictationLanguage.Offer(uk))
    check(dictationLanguage(arabic, listOf(uk), listOf("en-US", "fr-FR")) == DictationLanguage.Offer(us))
    check(dictationLanguage(arabic, emptyList(), listOf("", "invalid_tag", "und", "fr-FR")) == DictationLanguage.Offer(fr))
    check(dictationLanguage(english, listOf(uk), null) == DictationLanguage.Listen(uk))
    check(dictationLanguage(english, emptyList(), emptyList()) == DictationLanguage.Listen(english))
    check(dictationLanguage(english, listOf(fr), emptyList(), knownMissingTags = listOf("en-GB")) == DictationLanguage.Missing)
    check(dictationLanguage(english, listOf(fr), listOf("fr-FR"), knownMissingTags = listOf("en-GB")) == DictationLanguage.Offer(fr))
    check(dictationLanguage(english, listOf(fr), listOf("fr-FR"), offeredTag = "FR-fr") == DictationLanguage.Listen(fr))
    check(dictationLanguage(english, listOf(fr), listOf("en-US"), offeredTag = "fr-FR") == DictationLanguage.AlternativeNotReady)
    check(dictationLanguage(english, listOf(fr), null, offeredTag = "fr-FR") == DictationLanguage.AlternativeNotReady)

    var current = true
    val successThenTimeout = DictationSupportProbe { current }
    check(successThenTimeout.tryComplete())
    check(!successThenTimeout.tryComplete())
    val timeoutThenSuccess = DictationSupportProbe { current }
    check(timeoutThenSuccess.tryComplete())
    check(!timeoutThenSuccess.tryComplete())
    val cancelled = DictationSupportProbe { current }
    current = false
    check(!cancelled.tryComplete())
    check(!cancelled.tryComplete())
    println("14 selection checks and 6 one-shot/cancellation checks passed")
}
