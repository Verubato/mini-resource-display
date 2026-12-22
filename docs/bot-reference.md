# MiniResourceDisplay bot reference

Addon: MiniResourceDisplay, version 2.12.0, by Verz.
Supported interface versions (from the .toc): 120107, 120105, 120100, 16001, 50504, 40402, 38002, 38000, 30405, 30300, 20506, 11509. This covers retail (12.1.7), WoW Forever (1.60), and the Classic clients (Mists Classic, Cataclysm Classic, Wrath Classic, TBC Classic, Classic Era).
Saved variables: MiniResourceDisplayDB (account wide). Bundled libraries: LibStub, CallbackHandler-1.0, LibSharedMedia-3.0, LibUIDropDownMenu, MiniFramework.

## What it does

A simple personal-resource-style display: a movable health bar and power (mana/energy/etc.) bar for your character, with optional text, absorb shield, incoming heal and Brewmaster stagger indicators, an optional pet health bar, and on Classic clients a power tick marker that shows when the next mana/energy regen tick lands.

## Slash commands

- `/mrd` (also `/minird`, `/miniresourcedisplay`): opens the settings panel (Options -> AddOns -> MiniResourceDisplay).
- `/mrd reset`: resets all settings to defaults.
- `/mrd tick`: Classic clients only; prints power tick diagnostics (current power type, whether it ticks, polling state, time to next tick, five second rule remaining, and the recent gain history).
- Any other argument prints the command list.

## Features and behaviour

- Player bars: a health bar with a power bar below it, in a shared container. Either bar can be hidden. The stacking order of health, power, stagger and class power can be changed on the Bar Order subpanel; hidden bars leave no gap. Bar fill animates smoothly on clients that support status bar interpolation.
- Visibility: by default the display only shows in combat, fading in when combat starts and out when it ends (1 second each way). "Always show" keeps it visible; out of combat it then uses the "Out of combat opacity" value. "Hide when mounted" hides it while on a mount or a flight path, even with "Always show" on.
- Moving: drag the bars with the left mouse button; position is saved. The "Locked" checkbox locks all bars (a locked frame also ignores the mouse). The player display's top edge defaults to 123 pixels below screen centre; the pet bar's to 155.5 pixels below. Positions are kept by the top edge, so when a row appears or disappears (class power pips in cat form, the stagger bar) the display grows or shrinks downward and the top stays put. Positions saved by 2.9.0 or earlier are converted to the top edge once on the first load, without moving the bars.
- Text: current/max values on each bar, abbreviated for large numbers (e.g. "1.2K"). "Percentages" switches to percent. "Hide text suffix" drops the "%" and abbreviation suffixes and shows raw numbers.
- Health colour: green by default, or your class colour with "Class color health".
- Power colour: follows the standard Blizzard colour for your current power type (mana blue, rage red, energy yellow, and so on) by default.
- Shields (absorbs): a shield overlay fills the empty part of the health bar for absorbs; when absorbs exceed missing health, an overshield overlay fills backwards from the right edge of the bar. Colour and opacity are configurable; the whole indicator can be turned off.
- Incoming heals: a prediction bar in the empty part of the health bar for heals in flight, colour configurable (green by default). It can be turned off.
- Power cost prediction: while the player hard-casts a spell, the part of the power bar's fill the cast will spend is shaded on the right end of the fill, in a configurable colour and opacity (cyan, 0.6 by default). It works for whichever power the bar is showing (mana, energy, rage, focus, and so on), only shades a cost of that same power, and is on by default. Instant casts, channels, and empowered casts are not shaded. It needs a client that can report spell costs.
- Stagger (Brewmaster monks only): a separate bar, by default under the power bar in Blizzard's order of health, power, then stagger. It fills with the damage still to come from stagger as a share of max health. It has text that follows Show text, Percentages and Hide text suffix, and on retail it shows the plain amount even with Percentages on, because the game hides the stagger amount from addon arithmetic. It updates on health, absorb and aura changes, and on spec change. One configurable colour (pale yellow by default); there is no light/moderate/heavy grading. On Mists Classic the chi row sits under it in the default order.
- Shapeshift mana (druids only): while the power bar shows something other than mana (cat form energy, bear form rage, moonkin astral power on retail), a separate thin mana bar shows your mana. Off by default. It sits Below or Above the power bar as its own row (the display grows downward and the top edge stays put), Inside the bottom of the power bar, or Manual, hung from the power bar's bottom edge at a vertical offset. Inside and Manual do not change the display's height, so a Manual bar can overlap the rows below. It always uses the mana colour, takes the same texture, background, and border as the other bars, and its text (None, current/max, or percentage) is set on its own page rather than by Show text. It hides in mana forms and whenever the power bar is hidden. Power cost shading stays on the power bar only.
- Pet bar: a separate health-only bar for your pet (no pet power bar). Off by default; only shows while a pet exists, and follows the same combat show/hide rules as the player bars. It has its own size and position but shares texture, text, colour and other appearance settings.
- Bar texture: chosen from LibSharedMedia "statusbar" textures. The default "Blizzard" is the stock UI status bar texture. Textures registered by other addons (e.g. SharedMedia) appear in the dropdown automatically, each row previewing its own texture next to the name; the list refreshes when the panel is opened. If a texture pack registers after login, the bars pick up the change automatically without a reload.
- Bar border: a border drawn around the health, power, stagger, and class power bars. The style is "Pixel" (the default, a 1px line that looks like the old black outline), "None", or any LibSharedMedia "border" entry. It has a size (1 to 5, and the border always sits just outside the bar), a colour, and an opacity. Above size 1 the gap between stacked bars, and between class power boxes, grows by 2 x (size - 1) so borders never cover a neighbouring bar above size 1; the "None" style adds nothing. Changes apply straight away without a reload, and a border pack that registers after login is picked up automatically. A saved `Border = false` from an older version becomes the "None" style once. Bar text is drawn above the borders.
- Power tick (Classic clients only): a vertical marker sweeps across the power bar and restarts on every server regen tick (2 second cadence). Mana and energy only. The marker hides at full power, and for mana it hides while the five second rule is active and until the next real tick reveals the cadence. Energy ticks are recognised by the 20-energy tick amount (40 with Adrenaline Rush), so procs and refunds are ignored.
- Class power: a row of pips, by default at the bottom of the display, for combo points, holy power, soul shards, chi, arcane charges, essence, and runes. On by default; per-spec visibility lets you hide it for specs that do not use the resource.

The display loads after you first enter the world, so it appears shortly after the loading screen, not at the login screen.

## Settings

All settings apply immediately. "Reset to defaults" (button at the top right of the main panel, with a confirmation popup) or `/mrd reset` restores everything.

### Main panel (MiniResourceDisplay)

Settings section:

| Option | Default | What it does |
|---|---|---|
| Locked | Off | Locks the position of all bars |
| Always show | Off | Show always instead of only in combat |
| Show text | On | Show hp and power text inside the bars |
| Percentages | Off | Show health and power as percentages |
| Show pet bar | Off | Separate health bar for your pet |
| Show health bar | On | |
| Show power bar | On | |
| Class color health | Off | Use your class colour for the health bar |

Size section:

| Option | Default | Range |
|---|---|---|
| Width | 150 | 100-400, step 10 |
| Height | 15 | 8-50, step 1 (per bar) |
| Text Size | 11 | 8-32, step 1 |

Pet Bar section:

| Option | Default | Range |
|---|---|---|
| Width | 150 | 100-400, step 10 |
| Height | 15 | 8-50, step 1 |

### Look & Feel subpanel

| Option | Default | What it does |
|---|---|---|
| Texture | Blizzard | Dropdown of LibSharedMedia statusbar textures |
| Background opacity | 1 | 0-1, step 0.05. Alpha of the dark background behind the health, power, stagger, and class power bars |
| Border style | Pixel | Dropdown: None, Pixel, then LibSharedMedia "border" entries (LibSharedMedia's own None is not repeated) |
| Border size | 1 | 1-5, step 1. Thickness of the border, drawn just outside the bar |
| Colour (swatch) | Black, opacity 1 | Colour and opacity of the border |

### Shield subpanel

| Option | Default | What it does |
|---|---|---|
| Show shields | On | Show the absorb/shield indicator on the health bar |
| Colour (swatch) | White, opacity 1 | Colour and opacity of both shield overlays |

### Incoming Heals subpanel

| Option | Default | What it does |
|---|---|---|
| Show incoming heals | On | Show the incoming heal prediction on the health bar |
| Colour (swatch) | Green | Colour of the incoming heal prediction bar (no opacity control) |

### Power Cost subpanel (panel does not exist on clients that cannot report spell costs)

| Option | Default | What it does |
|---|---|---|
| Show power cost prediction | On | Shade the part of the power bar the current cast will spend |
| Colour (swatch) | Cyan (0, 1, 1), opacity 0.6 | Colour and opacity of the shaded cost |

### Stagger subpanel (monks on retail and Mists Classic only; panel does not exist otherwise)

| Option | Default | What it does |
|---|---|---|
| Show stagger | On | Show a bar for the damage still to come from stagger, measured against max health. Only Brewmasters see it |
| Colour (swatch) | Pale yellow (1, 0.98, 0.72) | Colour of the stagger bar (no opacity control) |
| Height | 10 | 8-50, step 1 |

### Shapeshift Mana subpanel (druids only; panel does not exist for other classes)

| Option | Default | Range / notes |
|---|---|---|
| Show mana when shapeshifted | Off | Show a mana bar while a form's power is not mana |
| Position | Below | Below, Above, Inside, or Manual |
| Gap | 0 | 0-20, step 1. Space between the mana bar and the power bar, Below and Above only. Borders above size 1 add to it as they do between other rows |
| Manual Vertical Offset | 0 | -200 to 200, step 1. Manual only. + up, - down, 0 sits directly below the power bar |
| Mana Bar Text | None | None, Current / max (uses the power text format), or Percentage. Ignores Show text; Hide text suffix still applies |
| Mana Text Size | 10 | 8-24, step 1 |
| Height | 6 | 2-30, step 1. Inside, it is never taller than the power bar |

### Power Tick subpanel (Classic clients only; panel does not exist on retail)

| Option | Default | Range / notes |
|---|---|---|
| Show power tick | On | Marker sweeping across the power bar, restarting on every regen tick |
| Thickness | 2 | 1-10, step 1 |
| Colour (swatch) | White, opacity 1 | Marker colour and opacity |

### Class Power subpanel

| Option | Default | Notes |
|---|---|---|
| Show class power | On | Row of pips for combo points, holy power, soul shards, chi, arcane charges, essence or runes, whichever applies to your class. Pips use your class colour, except retail Death Knight runes, which follow your spec colour |
| Show on (per spec/class checkboxes) | On | One checkbox per spec (or per class where the resource isn't spec-gated) that has the resource on this client; unticking one hides the row on that spec |
| Height | 10 | 4-30, step 1 |
| Spacing | 2 | 0-10, step 1 (gap between pips) |

### Bar Order subpanel

Up and Down buttons for each bar this character can show (stagger only for monks, class power only where the class has one). Each press swaps the bar with its nearest listed neighbour. The order is saved account-wide as `BarOrder`, default Health, Power, Stagger, ClassPower. Unknown or missing keys in saved data are dropped or appended in default order. A druid's shapeshift mana bar is not in the list; it always travels with the power bar.

### Misc subpanel

| Option | Default | Range / notes |
|---|---|---|
| Hide when mounted | Off | Hides the player and pet bars while on a mount or a flight path. Druid travel and flight forms do not count |
| Hide text suffix | Off | Hides "%" and abbreviation suffixes such as "K" |
| Out of combat opacity | 1 | 0-1, step 0.05; only applies while "Always show" is on |

## Hidden settings (saved variables only, no UI)

These exist in MiniResourceDisplayDB but have no options widget:

| Key | Default | Effect |
|---|---|---|
| Font | Fonts\FRIZQT__.TTF | Bar text font |
| FontFlags | OUTLINE | Font outline flags |
| FontShadow | true | Drop shadow on bar text |
| Gap | 0 | Vertical gap between health and power bars |
| Padding | 2 | Container padding around the bars |
| HealthColor | 0,1,0 (green) | Health bar colour when class colour is off |
| PowerColor | 0.2,0.6,1.0 | Power bar colour when PowerUseTypeColor is off |
| PowerUseTypeColor | true | Colour the power bar by power type |
| FadeInDuration / FadeOutDuration | 1 / 1 | Combat fade times in seconds |
| HealthTextFormat / PowerTextFormat | %s/%s | Text format for current/max |

## Version-gated behaviour

- Power tick: only on Classic-lineage clients (Classic Era, TBC Classic, Wrath Classic, Cataclysm Classic, Mists Classic). On retail the Power Tick panel, the `/mrd tick` command, and the marker do not exist, because retail regen is continuous. WoW Forever does not get it either: it does regen in ticks, but the game hides power values from addons there, so a tick cannot be detected.
- Stagger: only for monks on clients with the stagger API (retail and Mists Classic). On retail the stagger amount is hidden from addon arithmetic, so the bar is filled by the game itself and its text shows the amount rather than a percent.
- On Midnight clients the addon uses the game's heal prediction calculator for absorbs and incoming heals instead of direct arithmetic; behaviour is the same for the user.
- Percent text uses the game's own percentage APIs where available, with a manual calculation as fallback on older clients.
- Class power: which resource shows, and whether it is keyed by spec or by class, depends on the client. Mists Classic gets chi on every spec plus burning embers/shadow orbs on their one spec each; other Classic clients before Mists have no spec API, so a resource only appears once the client's own max power confirms it exists (holy power and soul shards are absent before those clients added them), and rows are keyed by class rather than spec. Every non-mainline client reads combo points from the target rather than the player, refreshing on target change. Runes show on Death Knights on every client that has them.

## Troubleshooting by symptom

- Bars are not showing: by default they only show in combat. Turn on "Always show" to see them all the time. The display also only appears after entering the world.
- Bars disappear on a mount or flight path: "Hide when mounted" on the Misc panel is on.
- Bars are invisible out of combat even with Always show: check "Out of combat opacity" on the Misc panel; 0 makes them fully transparent.
- I cannot move the bars: untick "Locked" on the main panel, then drag with the left mouse button.
- Bars are stuck in the wrong place / off screen: use "Reset to defaults" or `/mrd reset`; positions are part of the settings. Bars are clamped to the screen while dragging.
- Pet bar not showing: "Show pet bar" must be on and you must currently have a pet. It also follows the combat visibility rules. The pet bar has no power bar by design.
- No power tick marker: it exists on Classic clients only, and not on WoW Forever. It also hides at full power, and for mana it hides during the five second rule after spending mana and stays hidden until the next real regen tick is observed. Rage, focus and runic power never tick. `/mrd tick` prints what the detector currently sees.
- Power tick marker seems out of sync: the cadence is inferred from observed regen gains, so it needs a tick or two to lock on after zoning or switching forms/power type. `/mrd tick` shows the recent gain intervals.
- Border I want is not in the dropdown: only LibSharedMedia "border" entries appear. Border packs come from addons such as SharedMedia. Install one and reopen the settings panel; the list refreshes on open.
- Texture I want is not in the dropdown: only LibSharedMedia "statusbar" textures appear. Install an addon that registers them (e.g. SharedMedia) and reopen the settings panel; the list refreshes on open.
- No stagger bar: you must be a monk in the Brewmaster spec, "Show stagger" on the Stagger panel must be on, and you must have damage staggered. The panel only exists for monks on retail and Mists Classic.
- No power cost shading: it only shows while hard-casting a spell that costs the same power the power bar is showing, so instant casts, channels, empowered casts, and spells that cost a different power do nothing. "Show power cost prediction" on the Power Cost panel must be on.
- No shapeshift mana bar: you must be a druid, "Show mana when shapeshifted" on the Shapeshift Mana panel must be on, and the power bar must be shown. It hides in caster form and any other form that uses mana.
- No incoming heal bar: "Show incoming heals" on the Incoming Heals panel must be on.
- No shield/absorb overlay: "Show shields" on the Shield panel must be on, and the unit must actually have an absorb.
- Text shows numbers instead of percent (or the reverse): toggle "Percentages" on the main panel. "Hide text suffix" removes the "%" sign and abbreviation letters.
- The bars have no text: "Show text" on the main panel, and note text only appears on bars that are shown.
- One bar missing: "Show health bar" / "Show power bar" hide individual bars; with both off the whole display hides.
