# Localization against current iOS practice

Sources read on 2026-12-22. Code lines are those of commit `10ea1d22`.

## Recommendation for Flo

**Keep the system. Do not refactor it. Fix four small gaps.**

The base is what Apple recommends today: one String Catalog, the iOS per-app language, system formats, and tests in a real and a double-length language.
`L()` is a thin wrapper on Apple's own call, so it is not a second system.
Inside that system, two things have more than one way: plurals and engine messages. Changes 1 and 2 leave one way.

| Change | Why | Cost |
| --- | --- | --- |
| 1. The app words every engine failure with `L()` | Three messages have no German text; the others match by their English text | One small PR: a typed failure instead of a text at the engine border, about 14 messages, tests |
| 2. One way for plurals: `L("\(count) works")` | Three ways exist, and one runs JavaScript for a debug mode | One small PR: 8 calls, 4 Search labels, one walk check. Needs a language walk (macOS time) |
| 3. The check finds unused keys | Two keys are dead and the check is green | A few lines in `l10n_check.py`, two keys deleted. Linux only |
| 4. Comments and a `TRANSLATION.md` | No key has a comment for a translator | Term list: one short file. Comments: 598 keys, so write them only before a third language or an outside translator |

Changes 1 to 3 fit in one PR. None is urgent. Change 1 is the only one that a listener can see.

## Where we follow practice

| Apple's practice | Klassik |
| --- | --- |
| String catalogs hold the strings, translations and plurals in one place [1] | Two catalogs: `Klassik/Localizable.xcstrings` (598 keys, 26 with plurals) and `Klassik/InfoPlist.xcstrings` (1 key). All have German |
| Start with texts in the code. Generated symbols suit a project that wants more control over its strings; both ways are valid [2, 18:34 to 19:31] | English literals are the keys (`AGENTS.md:51`) |
| SwiftUI literals localize themselves; other Swift code uses `String(localized:)` [3] | `L()` calls `String(localized:)` (`Klassik/Localization.swift:144-147`, `201-203`) |
| iOS picks the app language from the listener's order and the app's languages [4] | No picker in the app and no override (`Localization.swift:88-91`); languages in `project.yml:41` |
| Formatters write dates and numbers [5] | Helpers around `formatted()` (`Localization.swift:212-268`) |
| Test each language, and the double-length pseudolanguage for layout [6, 7] | `LanguageScreens` does both (`KlassikUITests/ScreensTests.swift:6535-6545`, `6694`, `6770`) |
| Look for truncated text after a translation [8, 8:37 to 9:17] | The check refuses truncation without a reason (`scripts/l10n_check.py:349-362`) |

The Linux check is our own addition. Xcode fills a catalog on each build [1], but our agents have no Mac and edit the catalog by hand.
The check does that part of Xcode's work: missing keys, missing texts, plural forms and format specifiers (`l10n_check.py:149-192`, `314-326`). Keep it.

## Where we differ

**1. Engine messages.** The engine returns English sentences (`KlassikEngine/TrackTransfer.swift:730-742`).
The app looks them up by that English text and cuts the HTTP status out of the sentence (`Localization.swift:181-187`, `Klassik/PlaybackSession.swift:795`).
A changed word in the engine loses the translation, and the check reads only `Klassik/` (`l10n_check.py:317`).
Three texts are missing from the catalog: Opus and Ogg "is not supported on iOS" (`KlassikEngine/PlaybackTrack.swift:55-56`) and "Audio reading ended after…" (`KlassikEngine/PCMReader.swift:25`).
`Klassik/AudioQuality.swift:15` also draws the Opus and Ogg texts without a lookup.
Apple gives a module its own catalog through `#bundle` [3]. For us the app should word the failures: one catalog stays, and the engine stays free of app texts.

**2. Plurals.** Apple's way is an interpolated number and plural forms in the catalog [1]. We have three ways:

- `L("\(number) works")` (`Klassik/WorkIndex.swift:591`): Apple's way.
- `L("%lld works", count: count)` (`Klassik/LibraryView.swift:405`), 8 calls. In double-length mode it reads the compiled plural file and asks JavaScript for the plural form (`Localization.swift:151-178`). That code serves only the doubled test, but it ships in the app.
- `count == 1 ? L(one) : L(many)` (`Klassik/Search.swift:271`). This rule is wrong for languages with more than two forms. The catalog already has the plural keys, such as `%lld Composers`.

The trade-off: the doubled walk checks one doubled count (`ScreensTests.swift:6773-6776`).
Without the special code, that count may show raw markers in the doubled mode, so the check must go or change. A CI walk must show which.

**3. Unused keys.** The check trusts the `stale` mark (`l10n_check.py:155`). Xcode sets that mark when it syncs a catalog after a build [9, 12:34 to 13:08], and no step of ours does that.
No Swift code uses `Choose Composer Again` or `Technical Details`. The check already collects every use of a key for `--review` (`l10n_check.py:472-499`).

**4. Context for translators.** Apple calls a comment "really, really important" [10, 5:07]. For agents, it recommends a term list and tone rules in a `TRANSLATION.md` that `AGENTS.md` names [8, 12:02 to 12:46].
We have neither. Our German exists and has its own review tool, so the term list comes first.

## Differences to leave alone

- **Generated symbols instead of texts.** This would touch nearly every view and 477 `L(` uses. Apple's tool for it is in the Xcode editor [11]. Apple does not ask for the change.
- **`String(localized:)` instead of `L()`.** The same call with a longer name. No gain.
- **`LocalizedStringResource` for custom components.** Apple recommends this type [3]; ours take a `String` key (`Klassik/Design.swift:220-232`, `AGENTS.md:51`). The compiler then cannot tell a key from a tag. The Linux check covers literals. Change a component when other work touches it.
- **Locale in the format helpers.** `Locale.current` already follows the per-app language [12], so `Localization.swift:131-134` is mostly a safeguard. It does no harm; removal touches about 50 calls.
- **Review state.** The catalog has its own states [9, 13:45 to 14:27], and Xcode marks agent texts `machine_translated` [13]. We require `translated` (`l10n_check.py:179`) and keep the review state on one machine (`l10n_check.py:430-432`). This is enough for one reviewer.
- **A UI test run for every configuration.** XCTest can do this [14], but it multiplies macOS time.

## Limits

- Nothing was built. It is not proven that an Xcode build finds every `L("...")` literal. Before anyone syncs the catalog in Xcode, set keys that code builds at run time to manual, or Xcode marks them stale [9, 13:03 to 13:16].
- A new language needs a look at the plural table (`l10n_check.py:42-47`). Unknown languages get "one, other", and Turkish has only "other" there, while CLDR gives it "one" and "other" [15]. English and German are correct.

## Sources

1. Apple, [Localizing and varying text with a string catalog](https://developer.apple.com/documentation/xcode/localizing-and-varying-text-with-a-string-catalog)
2. WWDC25, [Code-along: Explore localization with Xcode](https://developer.apple.com/videos/play/wwdc2025/225/)
3. Apple, [Preparing your app's text for translation](https://developer.apple.com/documentation/xcode/preparing-your-apps-text-for-translation)
4. Apple, [QA1828: How iOS determines the language for your app](https://developer.apple.com/library/archive/qa/qa1828/_index.html) (2016, archived)
5. Apple, [Preparing dates, currencies, and numbers for translation](https://developer.apple.com/documentation/xcode/preparing-dates-numbers-with-formatters)
6. Apple, [Testing localizations when running your app](https://developer.apple.com/documentation/xcode/testing-localizations-when-running-your-app)
7. Apple, [Preparing your interface for localization](https://developer.apple.com/documentation/xcode/preparing-your-interface-for-localization)
8. WWDC26, [Translate your app using agents in Xcode](https://developer.apple.com/videos/play/wwdc2026/213/)
9. WWDC23, [Discover String Catalogs](https://developer.apple.com/videos/play/wwdc2023/10155/)
10. WWDC22, [Build global apps: Localization by example](https://developer.apple.com/videos/play/wwdc2022/10110/)
11. Apple, [Using generated localizable symbols in your code](https://developer.apple.com/documentation/xcode/using-generated-localizable-symbols-in-your-code)
12. Apple, [Locale.current](https://developer.apple.com/documentation/foundation/locale/current)
13. Apple, [Localizing your app using agents](https://developer.apple.com/documentation/xcode/localizing-your-app-using-agents)
14. Apple, [runsForEachTargetApplicationUIConfiguration](https://developer.apple.com/documentation/xctest/xctestcase/runsforeachtargetapplicationuiconfiguration)
15. Unicode CLDR, [plurals.xml](https://github.com/unicode-org/cldr/blob/main/common/supplemental/plurals.xml)
