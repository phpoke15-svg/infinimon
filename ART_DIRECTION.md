# Infinimon art direction

One rule above all: **the creature is the loudest thing on the screen.** Everything else is calm.

## Color

| Role | Value |
|---|---|
| Ink (text, dark panels) | `#1f1628` |
| Paper (pages) | `#ebe7ee` |
| Quiet button | `#cfc6d6` |
| Go (helpful action) | `#0b6566` |
| Hot (the one main action) | `#b3263f` |
| Sticker edge | `#fff6e4` |

Rarity has two sets. **Solid** is for badges and frames, and white text must be readable on it. **Glow** is for light on dark.

| Tier | Solid | Glow |
|---|---|---|
| Common | `#5b4d63` | `#cdd3e4` |
| Uncommon | `#00736f` | `#3fe0a8` |
| Rare | `#2160c4` | `#4da6ff` |
| Epic | `#8a2fc0` | `#c466ff` |
| Mythic | `#c81e56` | `#ff5590` |
| Legendary | `#8f5a00` | `#ffc63f` |

Never show rarity by color alone. The word is always there too.

## Creatures on cards

1. The camera frames the real outline of the creature, so nothing is ever clipped and nothing floats in empty space. Width fills up to 87%, height up to 80%.
2. Bright creatures get the deep backdrop (`DEEP`). Dark creatures get the pale one (`CARD`). `isBright` decides.
3. Every creature gets the cream sticker edge and one soft ground shadow.
4. Backdrops are two flat tones and a soft light. No patterns or props.
5. Hybrids have one loud part (the signature, scale 1.46) and at most one quiet extra (.86). Never two loud parts.
6. Foil goes **behind** the creature. It never tints the creature or any text.

## Type

- Barlow Condensed for names and headings, Barlow for everything else.
- Creature names are the largest text on any card. Body text is at least 14px on screen.
- Sentence case. Short lines. One idea per line.

## Share card

900 x 1260. Frame and badge in the tier color, art 800 x 610, then tag, one-line quirk, parents, four facts, footer. Long names shrink to fit. Quirks wrap to two lines.

## The reveal

| | Common | Uncommon or mutation | Rare | Epic and up |
|---|---|---|---|---|
| Charge | 0.75 s | 1.3 s | 1.6 s | 1.8 s |
| Freeze | none | 0.09 s | 0.15 s | 0.2 s |
| Burst, rays, shake | small burst | yes | yes | strongest |

Tap anywhere to skip. Fast reveal cuts the charge to 0.3 s. Particles fly out from behind the card and never cover the face.

## Touch and motion

- Buttons press down 2px. Cards lift on hover only where a real pointer exists.
- Cards marked `data-tilt` lean toward the finger and show a glare while touched.
- Stat bars grow and numbers count up once, when a page first opens.
- Tap targets are at least 40px tall.
- **Reduced motion** (device setting or Settings > Motion) removes shake, tilt, flashes, freeze and count-ups. Nothing is lost except movement.

## Page order

Creatures first, actions second, explanations last. One hot button per page.

## Where it lives

`v3/story.js` (quirks, stamps, card art), `v3/reveal.js`, `v3/card.js`, `v3/daily.js`, `v3/feel.js`, `v3/look.css`. All are joined into `index.html` by `v3/up59.py`. Run `v3/visual_audit.py <label>` after any visual change.

## Interface, rank and movement (January 2027)
- Top left: player badge (rank ring, name, glims), place card, mini map, one goal card. Top right: three round buttons. Bottom: icon dock. Action buttons sit under the right thumb.
- One goal at a time. Order: first steps, rank trial, daily goal. Never stack goal cards.
- Sheets have a fixed header with a round close button. The main action stays pinned at the bottom when the page scrolls.
- Battle: your monster low left, rival high right, name plates over the picture, health green, then yellow, then red. Odds and details sit behind a tap.
- Icons come from `icons.js` only: single colour, 24 unit grid. No emoji.
- Running: feet land where the ground is (0% slide), a real flight phase, arms opposite legs, lean grows with speed, speed eases in and out. Full speed adds dust, a slightly wider view and a step sound on each landing. All of it turns off with reduced motion, except the step sound.
- Trees between the camera and a monster or player fade out.
- Ranger Rank sets limits (level, egg slots, alphas) and bonuses. Every limit must say which rank lifts it.
- Daily gifts never reset for a missed day.
- Strongholds: ruin, then timber palisade, then grey stone, then pale stone with blue roofs. Always visible through the town arch.
- Live players: channel per 64 step map square, at most 7 people each. `live.json` set to {"live":0} turns it off everywhere.
