# TallySeam design system

How TallySeam looks and moves, and why. Read it before you add or change a screen. The rules are built into the components
named here: use a component and you follow the rule. `tools/check_sources.py` refuses buttons, corners and distances that
don't come from them.

To see every component at once, open Settings > Developer Diagnostics > Components in a Debug build, or launch with
`--tallyseam-screenshots --tallyseam-gallery`.

## Character

TallySeam is a calm place to look at money. It takes its look from tailoring: forest green cloth, cream paper, one coral
thread.

- **One thing first.** Each screen has one amount or one action that matters most. Everything else is quieter.
- **The stitch marks what is important.** It is on the green panel of a screen and on nothing else. If everything is stitched,
  nothing is.
- **Say what is true.** An amount that can't be worked out is never shown as zero. What is hidden says "hidden".
- **Nothing hurries.** No pulsing, no countdown, no red for something that isn't wrong.

## Tokens

In `TallySeam/Utilities/DesignTokens.swift`.

### Distance: `Space`

| Name | Points | Use |
|---|---|---|
| `xxs` | 4 | A title and the line that belongs to it |
| `xs` | 8 | Parts of one control |
| `s` | 12 | Rows of a card; buttons of a group |
| `m` | 16 | Inside a card, between cards, the screen's edge |
| `l` | 20 | Groups inside a card |
| `xl` | 24 | Inside a sheet or a full-screen message |
| `xxl`, `xxxl` | 32, 40 | Around a picture or a welcome |

1 and 2 points are allowed inside a single small control, to line up a symbol or a chip, and 64 around an empty screen. No other
number is.

### Corners: `Radius`

Always continuous. Bigger things have rounder corners.

| Name | Points | Use |
|---|---|---|
| `small` | 8 | Thumbnails, tags, day cells |
| `field` | 12 | Fields, compact buttons, notes inside a card |
| `segmented` | 14 | The track of a segmented control |
| `button` | 16 | Full-size buttons |
| `card` | 18 | Cards |
| `panel` | 20 | The green stitched panel |
| `sheet` | 24 | Results and celebrations |

**Corners inside corners.** Something set inside a rounded shape takes that shape's radius minus the distance to its edge,
once. A segmented control's key is `segmented` minus the track's padding. `SeamShape.innerRadius(outer:inset:)` does it.

### Height: `ControlHeight`

`button` is 52 points, `minTap` is 44. Both are minimums: a control grows with its text and never cuts it off.

### Type: `Typography`

| Name | Use |
|---|---|
| `screenTitle` | The title inside a full screen message or the welcome |
| `heroAmount` | The one amount a screen is about |
| `cardAmount` | An amount on a card |
| `sectionTitle`, `cardTitle` | Titles |
| `body` | Everything people read |
| `secondary`, `helper` | What supports it |
| `button`, `compactButton` | Buttons (set by the button style) |

Every style grows with Dynamic Type. Never set a size in points. Amounts have digits of one width.

An amount doesn't shrink to make room for its label: it moves below the label instead (`AmountRow` does this). Only an amount
that is too long for a whole line gets smaller, with `.amountLine()`.

### Colour: `Theme`

Every colour has a light, a dark and an increased contrast version. Use the name of the purpose, not of the colour.

| Purpose | Names |
|---|---|
| Layers | `background`, `surface`, `elevated`, `surfaceSelected` |
| Text | `textPrimary`, `textSecondary`, `textDisabled` |
| Actions | `primaryAction`, `secondaryAction`, `brandText` |
| Money | `income`, `expense` |
| Messages | `warning`, `success`, `destructive`, `destructiveFill` |
| On the green panel | `onPanel`, `onPanelSecondary`, `panelStitch`, `panelInk` |
| Lines | `divider`, `controlBorder`, `stitch` |

Coral is thread. It is never text on a light background, because it doesn't have enough contrast there.

## Components

| Component | Use |
|---|---|
| `.buttonStyle(.tally(kind))` | Every full-size button with a background |
| `.buttonStyle(.quiet)` | A small button inside a row or a card |
| `EvenButtons` | Two buttons beside each other, equally wide; below each other when the words need it |
| `BottomActionArea` | One or two buttons that stay at the bottom of the screen |
| `.hero()` | The green panel with its stitch |
| `SeamShape`, `SeamStitch` | The panel's outline, for something `.hero()` doesn't cover |
| `PanelSegmentedControl` | Choices on a green panel (Month and Year) |
| `.card()`, `SummaryCard`, `AmountRow` | Cards and the amounts in them |
| `NoticeCard` | A message on a screen: information, warning, success or failure |
| `FullScreenMessage` | A message that takes the whole screen |
| `RecordsUnavailableCard` | Records that can't be read. Tries again by itself |
| `EmptyStateView` | Nothing recorded yet, with what to do about it |
| `LoadingState` | Waiting, with what for |
| `SetupPage`, `SetupHeading`, `SetupChoiceRow` | A page of Getting Started: one question, choices with a check mark, two equal buttons |
| `SharingNameRows` | Include My Name, wherever something is shared |
| `ProfileAvatar` | Initials on green |
| `PrivacyEyeButton` | Hides one kind of amount |

### Buttons

| Kind | Use |
|---|---|
| `.primary` | What most people came to do. One on a screen |
| `.secondary` | Everything else |
| `.destructive` | The last step of removing something |
| `.caution` | The main button of a warning |
| `.onPanel` | The main button on a dark green screen |

Buttons in a group are twins: as wide and as high as each other, with the same corners, padding and type, `Space.s` apart.
Only colour says which one matters more. The main one comes first.

```swift
// Right: one style, one container.
BottomActionArea {
    Button("Set Up TallySeam", action: start).buttonStyle(.tally(.primary))
    Button("Not Now", action: close).buttonStyle(.tally(.secondary))
}

// Wrong: two shapes, two heights, and a size of its own.
Button("Set Up TallySeam", action: start).buttonStyle(.borderedProminent).controlSize(.large)
Button("Not Now", action: close).padding(10).background(Color.gray, in: RoundedRectangle(cornerRadius: 10))
```

In a `List` or `Form`, a full-size button has a section of its own with `.listRowInsets(EdgeInsets())` and a clear row
background, so that the list doesn't cut its corners.

### The stitch

The panel and its stitch are the same shape, `SeamShape`. The stitch is that shape made smaller by 6 points on every side,
with 6 points less radius. The two edges are then parallel all the way round, corners included.

| | |
|---|---|
| Inset | 6 pt |
| Line | 1.25 pt, round ends |
| Stitch and gap | 5 and 5 pt as given to the system. Round ends make them look like 6.25 and 3.75 |

`StitchPattern.fitted` changes the gap by a fraction of a point, so that a whole and even number of stitches goes round and
one is centred at the top. All four corners get the same stitches, whatever the panel's size.

```swift
// Right.
content.hero()

// Right, for a shape of your own.
picture
    .background(Theme.heroGradient, in: SeamShape(cornerRadius: Radius.panel))
    .overlay { SeamStitch(color: Theme.panelStitch, cornerRadius: Radius.panel) }

// Wrong: the inset is taken off twice, by the padding and by the radius, and the corners run apart.
.overlay { RoundedRectangle(cornerRadius: 20 - 12).strokeBorder(style: StrokeStyle(dash: [5, 5])).padding(6) }
```

One stitched panel on a screen. Never on a card, a button, a field or a row. A widget and the watch have a straight seam
(`WidgetSeam`, `WatchSeam`) between two parts, because their corners belong to the system.

## Wide windows

iPhone Duo opens to a display twice as wide as a phone. `WideLayout` has the limits. They follow the width there is, never the
device or how it is held, and no ordinary iPhone reaches them.

| Component | Use |
|---|---|
| `CardStack` | The cards of a scrolling screen: one column, or two where each gets 330 points. `.spansColumns()` puts a card across both |
| `BrandList`, `BrandForm` | Stay at most 680 points wide, in the middle |
| `.readableWidth()` | The same for any other screen that scrolls. A row that scrolls sideways in it needs `.ownScrollMargins()` |
| `BrandSelectionList` | A list whose chosen row opens beside it |

- The two columns leave out the fold while the phone is held like a book.
- Every button in a bar has a name and a symbol (`Label`), because Duo puts the bars at the side, where only symbols fit, and
  the rest into a menu, where the names are shown. Cancel, Save and Done stay words.
- Opening or closing the phone never changes which views there are, only where they go. Otherwise typed text would be lost.

## Movement

`Motion` in `TallySeam/Utilities/Motion.swift` names each movement by what it is for.

| Name | Seconds | Use |
|---|---|---|
| `press` | 0.12 | A button under a finger |
| `reveal` | 0.18 | An amount shown again |
| `control` | 0.20 | A chip, a switch, Month and Year |
| `expand` | 0.26 | A section opening |
| `value` | 0.28 | A number changing |
| `content` | 0.30 | Part of a screen changing |
| `chart` | 0.50 | Rings, bars and charts |
| `achievement` | 0.50 | A medal |
| `story` | 0.80 | A Money Wrapped amount |

- Use `withMotion(_:_:)` or `.motion(_:value:)`, never `withAnimation` or `.animation`. They stand still with Reduce Motion.
- **Hiding is never animated.** An amount that fades out can still be read while it does.
- Nothing repeats, and nothing makes anyone wait: a screen can be used while it moves.

## Privacy

- A hidden amount is replaced, not blurred or covered. Its text isn't in the view, and VoiceOver says "hidden".
- Hiding one amount also hides what it could be worked out from.
- The privacy cover goes up when TallySeam stops being active, before iOS takes its picture for the app switcher. It comes
  down only after the screen underneath has been drawn with its amounts hidden.
- A setting that can't be read is not "off". The app stays closed, and widgets and the watch offer actions only.

## Widgets

The views are in `SharedUI/`, the words in `Shared/GlanceFaces.swift` and `Shared/ActionFaces.swift`.

- **A widget is never a closed door.** When it may show nothing it offers its action, with a drawn emblem. It doesn't say "Locked".
- **One state, one action.** The headline says how things are, the button what to do. Medium and large widgets have buttons of at least
  44 points; a small widget is one button as a whole.
- **Never by colour alone.** Every state has words and its own symbol. On a tinted Home Screen and on the Lock Screen iOS chooses the
  colours, so nothing may depend on ours.
- **What isn't known isn't good news.** Without a budget or readable records, a widget says so. It never says "on track" then.
- **The seam** is a straight line between today and the month on the large Daily Allowance, and a stitched edge on an emblem. No other
  decoration, and no animation but the system's.
- **Without amounts a bar moves in tenths**, so nobody can measure an amount from it.

## Accessibility

Every screen has to pass this, in light and dark:

- Everything that can be tapped is at least 44 × 44 points.
- Text has a contrast of at least 4.5 to 1, large text and the edges of controls 3 to 1. `DesignSystemTests` measures it.
- At the largest text size nothing is cut off, overlaps or shrinks away. Rows become columns
  (`dynamicTypeSize.isAccessibilitySize`), and buttons go below each other.
- A name in a list row uses `.titleLine()`: one line, and up to three at the accessibility text sizes.
- Colour is never the only sign. Income and expense also have a symbol or a sign, a chosen key also has the selected trait.
- VoiceOver reads a card as one sentence. The stitch and other decoration are hidden from it.
- What a button is called is what it says, so that Voice Control finds it.
- A chart has the same numbers as text.
- Long names, big and negative amounts and other currencies fit.

## Adding something

1. Look for a component above. Most things exist.
2. Build it from tokens. If a value is missing, ask whether the screen needs it before you add one.
3. Add it to `ComponentGallery`, and to this page.
4. Look at it in light, dark, increased contrast and the largest text, on the smallest and the largest iPhone.
5. Run `python3 tools/check_sources.py`.
