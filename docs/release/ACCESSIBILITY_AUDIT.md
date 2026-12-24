# Accessibility audit: 2.4.1

24 December 2026. From reading the code, 249 simulator pictures of 2.4 (iPhone 17 Pro, iOS 26.5, commit `79539ed`,
[run 51485741082](https://github.com/aravindmarri/tallyseam/actions/runs/51485741082)) and Apple's automatic audit in the same run.
Then 64 pictures of 2.4.1 at the largest text (commit `c38e32f`, [run 51518555818](https://github.com/aravindmarri/tallyseam/actions/runs/51518555818)).
**This is not a statement of compliance with WCAG.** Nobody has used 2.4 with VoiceOver, Voice Control or Switch Control on an iPhone.

| Check | Status | Evidence |
|---|---|---|
| Text contrast of the app's own colours, 4.5 to 1 | PASS | `DesignSystemTests` measures each pair, in Xcode with the corrections |
| Tap targets of the app's own controls, 44 points | PASS | `DesignSystemTests` for the shared sizes, in Xcode with the corrections. Not every control was measured |
| Home, Quick Add, achievements, Getting Started at the largest text | PASS | Pictures of the corrected screens on iPhone 17 Pro ([run 51642868823](https://github.com/aravindmarri/tallyseam/actions/runs/51642868823)): everything is whole and can be scrolled to. Small leftovers are below |
| Other screens at the largest text | PASS | 67 pictures of 2.4.1 on the smallest iPhone ([run 51658090903](https://github.com/aravindmarri/tallyseam/actions/runs/51658090903)): titles, charts, amounts and "Overall" are whole, and everything can be scrolled to. Add Money and Take Out in a savings goal broke into single letters; they now stand under each other, not seen again. Long words get a hyphen |
| Reduce Motion | NOT TESTED | The code answers to it. Only the check-in screens were recorded with it on (`SmartCheckInsUITests.testMotion`, passed) |
| VoiceOver: hidden amounts are not read out | PASS | Unit tests of the labels. Not heard on a device |
| VoiceOver: order, labels and reaching everything | NOT TESTED | Needs a person |
| Voice Control, Switch Control | NOT TESTED | Need a device |
| Bold Text, Increase Contrast, Reduce Transparency, Differentiate Without Color | NOT TESTED | The code answers to them. No pictures |
| Charts have a table or a description | PASS | Read in the code |

## Apple's automatic audit

The audit reports; it doesn't fail the run. These are its notes on eight screens, light and dark together:

| Note | Count | Judgement |
|---|---:|---|
| Dynamic Type partly unsupported | 82 | Mostly the tab bar, titles and segmented controls, which iOS draws. The amount in Quick Add is the app's own |
| Contrast failed / nearly passed | 55 / 2 | Many are text sliding under iOS's see-through bars. Not each one was followed up |
| Text clipped | 28 | Partly the same bars. Real ones are below |
| Potentially inaccessible text | 6 | Pictures that hold text |
| Hit area too small | 2 | Not reproduced; check on a device |
| Element without a description | Home's "…" menu | The code names it "Catch-up options". Check with VoiceOver |

## Seen at the largest text

- "$119.03" in Daily Allowance was tiny in 2.4. In 2.4.1 it is large and whole.
- Found in the pictures of 2.4.1 and corrected afterwards (RA-13): "$1,800.0" and "0" on two lines in Savings Goals, "$2,005." and
  "25" in Tally Global, "$300" and ".00" in Money Sent, the period in Reports cut off at top and bottom. All of these
  were seen whole at commit `0200cf3` on the smallest iPhone ([run 51539933416](https://github.com/aravindmarri/tallyseam/actions/runs/51539933416)).
  "Passphra-se" on a button: corrected, and seen whole as "Copy" ([run 51642868823](https://github.com/aravindmarri/tallyseam/actions/runs/51642868823)).
- Monthly check-in fields and the end of Money Wrapped: corrected (RA-13), **not seen**.
- Corrected (RA-30): long titles, chart labels, and the amount in Quick Add, which now grows with the text.
- Left, cosmetic: long words get a hyphen ("Regener-ate"), "Achieve/ment" breaks without one on the celebration's button, a long card name in Getting
  Started ends in "…", and iOS doesn't enlarge the Expense / Income / Transfer switch.

## To do on a device

Row 12 of [DEVICE_RELEASE_CHECKLIST.md](DEVICE_RELEASE_CHECKLIST.md), and sections 13 and 30 of
[DEVICE_ACCEPTANCE_TESTS.md](../DEVICE_ACCEPTANCE_TESTS.md).
