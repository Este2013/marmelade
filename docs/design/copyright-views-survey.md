# Copyright views: a survey of the library's 16 franchises

Read-only research, 2026-12-02, branch `feature/copyright-views`. Every tracklist
below was read through the MCP tools (`get_copyright`, `get_album`, `get_track`,
`find`); nothing was written. Genshin Impact gets only a short take (a separate
session covers it in depth).

How to read the confidence marks:

- **[data]**: the library already says it (album, title, disc, year, credit). A
  rule could derive it.
- **[game]**: needs knowledge of the game or show. I am reasonably sure.
- **[verify]**: my best guess. Check it before writing it through the API.

Refs (`track:N`, `album:N`) are given so the structure can be filled in later
without searching again.

---

## 0. The short version

| # | Franchise | Tracks in copyright | What it really is | Lead view | Worth a structure? |
|---|---|---|---|---|---|
| 1 | Puella Magi Madoka Magica | 18 (1 album) | TV + 3 films + character songs on one compilation | Broadcast | Yes, small |
| 2 | Date a Live | 60 (6 albums) | 5 TV seasons, a film, games; ~18 singing characters | Broadcast (+ Cast) | Yes |
| 3 | Clair Obscur: Expedition 33 | 154 (3 albums = 3 acts) | One game, 3 acts, ~20 locations, heavy leitmotifs | Map (Chapters first) | Yes |
| 4 | BONEWORKS | 31 | One game, ~10 levels + sandbox modes | Chapters | Light |
| 5 | Boomerang Fu | 6 | A party game's 6 songs | none (Menu card) | No |
| 6 | Celeste | 155 (OST 21 + 5 fan volumes 134) | A mountain climb + a 5-tier fan collab | Path (ascent) | Yes |
| 7 | Crypt of the NecroDancer | 42 (+42 remixes unfiled) | 4 zones × 3 floors, 4 soundtracks per floor | Versions grid / Path (descent) | Yes |
| 8 | Enter the Gungeon | 38 | 6 chambers down + secret floors | Path (descent, branches) | Yes |
| 9 | Footprints of the Traveller | 9 | Not a franchise: a Genshin album series | merge into Genshin | No |
| 10 | Hades | 30 | Escape upward through 4 realms | Path (ascent) | Yes |
| 11 | Pikselhjerte | 13 | One theme in six versions + jingles | Versions | No (Versions only) |
| 12 | Intravenous | 26 (2 albums) | Two games, VIP remixes | Chapters | Light |
| 13 | Hollow Knight | 79 (+15 unfiled) | 2 games, 2 kingdoms, DLC bosses | Map | Yes, best candidate |
| 14 | Shogun Showdown | 20 | A forked road of named locations | Path (with forks) | Yes, small |
| 15 | Genshin Impact | 1409 (39 albums) | Regions, versions, characters, events | Map | (other session) |
| 16 | Rain World | 229 (5 albums) | 3 campaigns, ~35 regions, threat music per region | Map (node graph) | Yes |

Main findings:

1. **Path is the most widely useful new view** (Celeste, Hades, Gungeon,
   NecroDancer, Silksong, Shogun Showdown, Strawberry Jam). It must support
   *up*, *down* and *forks*.
2. **A "Versions" view (variant grid) was not on the list and should be.** It
   lights up NecroDancer (4 soundtracks per floor), Pikselhjerte, Clair Obscur
   (music boxes, the three masks), Rain World (duplicates), Intravenous (VIPs),
   Celeste (heart-side mixes), and it is cheap: most pairings can be derived from
   title suffixes.
3. **Title patterns already encode a lot of structure**: `Threat - <Region>`
   (Rain World, 31 tracks), `(1-1)`, `(3-2 Hot)` floor codes (NecroDancer, 84
   tracks), `Area - Subtitle` (Clair Obscur), `(Bonus)`, `(VIP)`,
   `(Music Box)`, `(... Mix)`, `(Theme I..V)`, `with Shopkeeper`, `(Unused)`.
   Album = act / game / volume is right for Clair Obscur, Hollow Knight, Rain
   World, Intravenous, Celeste.
4. **Several franchises are under-filed**: Gods & Nightmares (15 tracks) is not
   in Hollow Knight, the NecroDancer remix album (42) is not in NecroDancer, and
   "Footprints of the Traveller" holds only Vol. 4 while Vols. 1–3 sit in
   Genshin.
5. **The model needs a "theme of" link** (track is *about* a character or boss,
   not sung by them): Clair Obscur's character themes, Hollow Knight's boss
   tracks and Genshin's character demos all need it, and none of them should
   be credited to the character as a performer.

---

## 1. Puella Magi Madoka Magica (copyright:1)

### What is there

One compilation, **album:522 *Puella Magi Madoka Magica Ultimate Best*** (2017, 18
tracks, Various Artists), filed at album level. Four characters (Madoka, Homura,
Sayaka, Mami); Kyoko is missing as a character. Three kinds of material:

- **Theme songs** by ClariS and Kalafina (Kajiura-composed for Kalafina).
- **Score excerpts** by Yuki Kajiura (Credens Justitiam, Sis Puella Magica!, She
  is a Witch, まだダメよ, Noi!).
- **Character songs** credited to characters with `creditedAs "… (CV:…)"`, mostly
  composed by Sho Watanabe.

### Structure

Parts (kind → name, release date):

| Part | Kind | Date | Tracks (role) |
|---|---|---|---|
| TV series | season | 2011 | `track:6004` Connect (**opening**), `track:6009` Magia (**ending**), `track:6006` Credens Justitiam (**score**, Mami's theme), `track:6007` Sis Puella Magica! (**score**), `track:6011` She is a Witch (**score**), `track:6018` まだダメよ (**score**), `track:6019` Noi! (**score**) |
| Beginnings / Eternal (films 1–2) | movie | 2012 | `track:6010` Luminous (**theme**), `track:6012` ひかりふる (**ending**, Eternal) |
| Rebellion (film 3) | movie | 2013 | `track:6020` Colorful (**opening**), `track:6021` 君の銀の庭 (**ending**) |
| Character songs | collection | — | Madoka: 6005, 6013, 6014, 6016; Homura: 6015; Mami: 6017; Sayaka: 6008 |

- [game] TV OP/ED and the Rebellion OP/ED above are well known. Luminous and
  ひかりふる for the 2012 films I am fairly sure of; [verify] which film each
  closes.
- [verify] Which of the score cues belong to the TV series versus the films. A
  single "Score" part would be honest if this is unclear.
- [verify] Where the character songs come from (several are probably from game
  or Blu-ray bonus releases). The "Character songs" collection needs no date.
- `track:6008` And I'm Home is, as far as I know, a **Sayaka & Kyoko duet**; the
  library credits Sayaka only ([verify], see data problems).

[data] derivable: character songs (credited performer is a character),
everything else needs knowledge.

### Views

- **Lead: Broadcast.** Three cards (TV 2011, Films 2012, Rebellion 2013) each
  with OP / ED slots, a "Score" shelf under TV, then a **character lane** with
  one chip per girl.
- **Timeline** is the same data on a date axis; with three dates it adds
  little. Story order equals release order here.
- Skin: each character's soul-gem colour (Madoka pink, Homura violet, Sayaka
  blue, Mami yellow, Kyoko red) as the accent of her card; witch-labyrinth
  collage texture as background at low opacity. Ambience: drifting paper
  cut-outs or slow-falling feathers (Rebellion), off under reduced motion.
- Idea the user may not have thought of: a **character lane that crosses
  parts**. Madoka has 4 songs; show them as a row under her name rather than
  scattering them by release.

---

## 2. Date a Live (copyright:2)

### What is there

60 tracks in 6 albums, all filed at album level:

| Album | Year | Tracks | Notes |
|---|---|---|---|
| album:527 「劇場版デート・ア・ライブ 万由里ジャッジメント」 | 2015 | 27 | Film OST *Mayuri Judgment*: score by 坂部剛 (Go Sakabe) + songs |
| album:529 Date a Live Best Selection | 2019 | 13 | OP/ED and character songs, track numbers 1, 4–15 |
| album:528 Date a Live Character Song Collection | 2020 | 16 | One song per character |
| album:524 S.O.S | 2022 | 1 | Alias says "Date a Live IV Ending Theme" |
| album:526 Paradoxes | 2024 | 2 | "Date a Live V Opening Theme" (+ coupling Golden Rain) |
| album:525 ヒトヒラ | 2024 | 1 | "Date a Live V Ending Theme" |

18 characters, all with CV credits (`creditedAs "夜刀神十香 CV: 井上麻里奈"`).
Notable: sweet ARMS is a unit of the voice actresses of Yoshino (Iori Nomizu),
Origami (Misuzu Togashi) and Mana (Misato) plus Kaori Sadohara; the Best
Selection credits the four members separately next to the group.

### Structure

Top-level parts, in **release order** (story order is the same except that the
film sits between S2 and S3 and games are side stories):

| Part | Kind | Date | Tracks (role) | Confidence |
|---|---|---|---|---|
| Season I | season | 2013 | `track:6069` Date a Live (sweet ARMS, **opening**), `track:6053` Hatsukoi Winding Road (**ending**, sung by the dating-sim heroines Ririko / Osananajimi / Senpai) | [game] |
| Season II | season | 2014 | `track:6073` Trust in you (**opening**), `track:6074` Day to Story (Kaori Sadohara, **ending**); Miku's songs `track:6075` Mermaid Love Story, `track:6078` Go☆サマーガール (**insert / character**) | [game] OP/ED; [verify] inserts |
| Mayuri Judgment | movie | 2015 | Score `track:6027`–`6046`, `6048`–`6050` (**score**; `track:6042` Mayuri, `track:6045`/`6046` Zadkiel are character/battle cues); `track:6051` Invisible Date (**theme**); `track:6026` Go☆サマーガール (**insert**); `track:6047` デート・ア・ライブ (**insert**, the S1 OP); `track:6052` Not Forget (Misato) | [verify] which is the film's theme vs ending |
| Season III | season | 2019 | `track:6076` Q&A (Tohka & Shiori) (**ending?**) | [verify] |
| Season IV | season | 2022 | album:524 S.O.S (**ending**); the S IV opening is not in the library | [data] from album alias |
| Season V | season | 2024 | album:526 Paradoxes (**opening**), Golden Rain (**coupling**), album:525 ヒトヒラ (**ending**) | [data] from album alias |
| Games | collection | 2013– | `track:6063` Not Forget (Rinne, *Rinne Utopia*), `track:6079` Date in Utopia, `track:6080` Installation, `track:6081` Key of Truth (**game themes**) | [verify] which game each belongs to |
| Character songs | collection | 2020 | album:528 one per character (Origami 6054, Reine 6055, Mana 6056, Miku 6057, Yamai twins 6058, Yoshino 6059, Kotori 6060, Tohka 6061, Mayuri 6062, Rinne 6063, Natsumi 6064, Kurumi 6065, Shido 6066) + 6070, 6071, 6072 from album:529 | [data] |

[data] derivable: S IV and S V parts and their OP/ED roles come straight from
album aliases ("TV Anime Date a Live V Opening Theme"). A rule "alias contains
`Opening Theme` / `Ending Theme` / `Insert Song`" would fill these.

Multi-membership is real here: the same song appears on several albums as
separate files (Go☆サマーガール 6026/6078, Invisible Date 6051/6077, Date a Live
6047/6069 with titles in different scripts). A part should be able to list "the
song" once and show both files, or the view should collapse duplicates.

### Views

- **Lead: Broadcast.** Season cards (I–V) with OP/ED slots, the film as a wide
  card between II and III, a "Games" shelf and a "Character songs" shelf.
- **Cast view** (new, see cross-cutting): one tile per Spirit with her colour,
  her VA, the seasons she appears in and her songs. Date a Live is *about* its
  heroines; this may be the view the user opens most.
- **Timeline** with a release / story toggle: this is the franchise that needs
  both orders (film and games interleave the seasons).
- Skin: a starry night-sky background with a faint "spacequake" ripple; accent
  per Spirit (Tohka violet, Kurumi red/black, Yoshino blue, Kotori red…).
  Ambience: slow falling sakura or drifting light motes.
- Idea: show **sweet ARMS → members → characters** as a small link in the Cast
  view: three of the four singers are also Spirits' voices.

---

## 3. Clair Obscur: Expedition 33 (copyright:3)

### What is there

Three albums by Lorien Testard (vocals Alice Duport-Percier), all 2025, filed at
album level, and discNo 1/2/3 match the acts:

| Album | Act | Tracks | Refs |
|---|---|---|---|
| album:7 | Act I | 60 | track:69–128 |
| album:8 | Act II | 68 | track:129–196 |
| album:9 | Act III | 26 | track:197–222 |

No characters are defined, though more than a dozen tracks are named after one.

### Structure

**Level 1 (auto, [data])**: Act I / Act II / Act III = album, ordered by disc.

**Level 2: locations.** Some come straight from titles of the form
`Area - Subtitle`; the rest need the game.

| Act | Location (part) | Tracks (role) | Confidence |
|---|---|---|---|
| I | Lumière (prologue city) | 71 Lumière, 72 Lumière à l'Aube, 73 Promenade dans Lumière, 74 Le Grand Café de Lumière, 76 Rêveries dans Lumière, 77 Nocturne pour Lumière (Violoncelle) (**area**); 78 The Departure (**event**); 83 Get Up! For Lumière! (**battle/boss**) | [data] names / [game] |
| I | Spring Meadows | 86 Spring Meadows - Beneath the Blue Tree (**area**), 85 Battling Breeze (**battle**) | [data] / [verify] |
| I | Flying Waters | 98 Flying Waters - Serpenphare (**area**), 95 Submerged Lights, 96 Electric Tides, 97 Goblu (**boss**) | [data] / [verify] |
| I | World map | 91 World Map - Taking Down the Paintress (**overworld**) | [data] |
| I | Gestral Village | 107 Entrance of the Village, 108 Gestral Market, 109 Gestral Merchant (**shop**), 110 Alicia (Gestrals), 111 Continuer à t'aimer (Gestrals), 112 Golgra's Throne, 113 Gestral Arena (**battle**), 114 Golgra (**boss**), 105 Gestral Summer Party | [data] mostly |
| I | Esquie's Nest | 116 Esquie's Bath, 117 François (**boss**) | [verify] |
| I | Camp | 118 Firecamp - Sciel, 119 Firecamp - Lune (**camp**) | [data] |
| I | other Act I cues | 79, 80, 81, 82, 84, 87–90, 92–94, 99–104, 106, 120–127 | [verify] each |
| II | Forgotten Battlefield | 132 Over the Fallen, 133 Divided Swords, 134 Dualliste (**boss**) | [verify] |
| II | Monoco's Station | 138 Follow the Steps of Monoco, 145 Monoco | [verify] |
| II | Snow areas | 137 Maelle's First Snow, 140 Ice's Caves, 141 When the Snow Cries | [verify] |
| II | Grandis | 139 Grandis Domain, 143 Grandis Refuge | [data] |
| II | Sirène | 168 Robe de Jour, 169 Robe de Nuit, 170 Tisser la Beauté, 171 Rouge d'Iris | [verify] |
| II | Visages | 173–175 Nocturne pour un Masque de Joie / Tristesse / Colère, 176–178 Aria pour un Masque…, 179 Idéal Mental | [verify] |
| II | Old Lumière / The Monolith | 161 Lumière s'éteint, 190 Vers le Sommet, 195 Paintress (**boss**), 196 L'Amour d'une Mère | [verify] |
| III | Epilogue / Lumière | 197 Lettre à Maelle, 208 Nuit sur Lumière, 211 Children of Lumière, 212 Renoir (**boss?**), 219 Clair-Obscur, 222 Maelle (**ending**) | [verify] |

**Character themes** (role **character theme**, subject = character, *not* a
performer credit): 69 Alicia, 70 Gustave, 71/72 Lumière (place, not person), 90
Lune, 115 Sciel, 129 Verso, 145 Monoco, 186 Clea, 194 Aline, 212 Renoir, 222
Maelle, 117 François, 116 Esquie. [data] for the names; creating character
artists for them is optional.

**Variant families** (high value here, mostly [data]):

| Family | Members |
|---|---|
| Music boxes (Act III) | 200 Verso ↔ 129, 202 Gustave ↔ 70, 203 Lumière ↔ 71, 204 Sciel ↔ 115, 205 Lune ↔ 90, 206 Alicia ↔ 69 |
| "Une vie à …" (each 11:00) | 128 à t'aimer (I), 213 à peindre (III), 220 à rêver (III) |
| "L'Amour d'un/une …" | 166 d'un Père, 185 d'une Soeur, 196 d'une Mère |
| Masks (3 × 2 grid) | 173/176 Colère… 174/177 Tristesse… 175/178 Joie (Nocturne vs Aria) |
| Continuer à t'aimer | 75 (Lune), 111 (Gestrals), 207 (Piano) |
| Alicia | 69, 110 (Gestrals), 206 (Music Box), 201 Lullaby for my Sister |
| Nightfall | 88 (Act I), 151 (Act II) |

### Views

- **Lead (first build): Chapters** by act, with location sub-groups. Works
  immediately because albums already are acts.
- **Then: Map** on the Continent (game art supplied by the user; the
  "World Map" track 91 glows when the expedition is "on the map"). The
  Monolith with the Paintress's number is the natural centre pin.
- **Versions / Threads** view shines here: the music boxes in Act III are
  echoes of Act I; showing them as a thread from original to music box tells
  the story without spoilers in titles.
- Skin: chiaroscuro (near-black background, warm gold accent), oil-paint
  texture. Ambience: drifting petals (the Gommage), slow; reduced motion shows
  a still petal layer.
- Idea: a **"33" counter** in the header (the Paintress's number) is a cheap,
  unmistakable touch.

---

## 4. BONEWORKS (copyright:4)

### What is there

**album:25 *Bonetones: The Boneworks OST*** (2019, 31 tracks, Michael
Wyckoff), `track:537`–`567`. Featured vocalists only in titles ("ft. Tim Na &
Hadrian McQuaig", "ft. Jonathan LaMarche").

### Structure

The game has ~10 story levels plus sandbox and arena modes. Titles map only
partly:

| Part | Kind | Tracks (role) | Confidence |
|---|---|---|---|
| Menu / Theme | hub | 537 Bone Theme (**title**), 538 Bone Rhapsody | [verify] |
| Museum | level | 542 The Museum | [data] |
| Runoff | level | 545 Runoff | [data] |
| Myth OS / Monogon | level | 551 Myth OS, 553 House of Monogon | [verify] |
| Arena | mode | 557 Fantasy Bone Arena, 547 Bone Battle (**battle**), 555/556 Opera de Ossium (+ Synth variant) | [verify] |
| Tactical Trial | mode | 566 Tactical Trial | [data] |
| Zombie Warehouse | mode | 567 Zombo Mode | [game] |
| Sandbox | mode | 564 Little Tuscany | [verify] |
| Other / ambient | — | 539–541, 543, 544, 546, 548–550, 552, 554, 558–563, 565 | [verify] |

Variants: 559 Midnight Void ↔ 561 Midnight Void Dark; 555 Opera de Ossium ↔ 556
(Synth). "Who Am I" (540) / "What Am I" (552) are a pair worth showing together.

### Views

Chapters (levels then modes) is enough. A Path is tempting (the story is a
linear descent into MythOS) but the mapping is too uncertain to be worth it
yet. Skin: grey-blue lab panels, a thin wireframe grid; ambience: none.

---

## 5. Boomerang Fu (copyright:5): not worth a structure

**album:2** (2020, 6 tracks, `track:26`–`31`). A title theme, a lobby song
(Ready Up) and four food-punned arena songs (Spilt Milk, Sliced Bread, Smashed
Avo, Banana Split), each "feat." one of three composers.

Minimal treatment that still looks intentional: a **menu card**. One part, the
theme as "Starter", Ready Up as "Lobby", the four arena songs as "Mains", each
with its featured composer as a byline. Pastel kitchen palette, a single
spinning boomerang icon in the header (static under reduced motion). No view
switcher at all (a heading with one word is fine).

---

## 6. Celeste (copyright:6)

### What is there

Filed per track (albumCount 0). Two very different things:

| Album | Year | Tracks | What |
|---|---|---|---|
| album:150 Celeste Original Soundtrack | 2018 | 21 (track:1503–1523) | Lena Raine; the game |
| album:151–155 strawberry jams vol. 1–5 | 2023 | 25 / 25 / 27 / 30 / 27 | Strawberry Jam fan collab: ~70 community composers |

The Strawberry Jam volumes follow a clear pattern [data]: each volume has a
**lobby theme** and its **heart-side "X Mix"** near the end, then `(Bonus)`
tracks:

| Vol. | Album | Lobby (my reading) | Lobby theme | Heart-side mix |
|---|---|---|---|---|
| 1 | album:151 | Beginner | 1531 Blueberry Bay (Ceph) | 1533 Blueberry Bay - Ebb and Flow Mix |
| 2 | album:152 | Intermediate | 1553 Raspberry Roots (BeanJammin) | 1555 Raspberry Roots - Tree of Life Mix |
| 3 | album:153 | Advanced | 1579 Mango Mesa (Ceph) | 1582 Mango Mesa - Relics of the Past Mix |
| 4 | album:154 | Expert | 1627 Starfruit Supernova (catapillie) | 1628 … - Pillars of Creation Mix |
| 5 | album:155 | Grandmaster | 1635 Passionfruit Pantheon (BeanJammin) | 1637 … - Apotheosis Mix |

[verify] the lobby names; the fruit-theme pattern is in the data, the
difficulty names are my knowledge. Vol. 1 also opens with 1529 Prelude and 1526
Strawberry Dreamland ([verify] the collab's hub/intro).

### Structure

```
Celeste Mountain (game, 2018)                 Path: ascent
  Prologue ............ 1503 Prologue
  1 Forsaken City ..... 1504 First Steps
  2 Old Site .......... 1505 Resurrections, 1506 Awake
  3 Celestial Resort .. 1508 Checking In, 1509 Spirit of Hospitality (chase)
  4 Golden Ridge ...... 1510 Scattered and Lost, 1511 Golden, 1512 Anxiety (event)
  5 Mirror Temple ..... 1513 Quiet and Falling, 1514 In the Mirror, 1515 Madeline and Theo (event)
  6 Reflection ........ 1516 Starjump, 1517 Reflection, 1518 Confronting Myself (boss), 1519 Little Goth
  7 The Summit ........ 1520 Reach for the Summit, 1521 Exhale
  Epilogue ............ 1523 My Dearest Friends (credits)
  8 Core .............. 1522 Heart of the Mountain
  (overworld) ......... 1507 Postcard from Celeste Mountain (menu / map)
Strawberry Jam (fan collab, 2023)             Path: five tiers
  Beginner … Grandmaster = vol. 1 … 5; each: lobby theme, maps in album order, heart-side mix, bonus
```

- [game] chapters 1–3, 5, 7, 8 assignments; [verify] the split of 1510/1511
  inside chapter 4, whether 1512 Anxiety closes ch. 4, and whether 1516/1519
  are ch. 6.
- Each Strawberry Jam track is one map; map names are not the track titles in
  every case, and there is no reliable order beyond the album's. Use album
  order.
- Height: the Summit's checkpoints are labelled in metres in the game; giving
  each chapter an altitude lets the Path view space them honestly.

Variants [data]: 1564 Clear Skies ↔ 1565 (Night Version); 1633 Cosmic Brain ↔
1643 (Shadowdrop Mix); the five lobby/heart-side pairs above. `(Bonus)` →
role **bonus** (1556, 1560, 1552, 1563, 1638, 1641, 1656, 1657).

### Views

- **Lead: Path (ascent).** Celeste is literally a climb; the playing chapter
  sits on the mountain silhouette. Strawberry Jam as a second, wider path of
  five tiers, coloured by tier.
- Should Strawberry Jam be in the same copyright? It is fan work. Keep it, but
  mark the part `official: false` and show it as a separate trail so the
  official climb stays clean.
- Skin: deep blue night, pink/teal accent (Madeline's hair: red with dash,
  blue without). Ambience: **snow** (light, falling upward on the Summit
  chapter is a nice detail); reduced motion: static flakes.
- Idea: the **B-side / C-side** remix albums and *Farewell* (ch. 9) are not in
  the library; the Path should look complete without them and gain nodes when
  they arrive.

---

## 7. Crypt of the NecroDancer (copyright:7)

### What is there

Two albums with the same title:

| Album | Year | Tracks | Filed? | What |
|---|---|---|---|---|
| album:11 Crypt of the Necrodancer OST | 2015 | 42 (track:265–306) | yes | Danny Baranowsky; originals + "with Shopkeeper" versions |
| album:10 Crypt of the Necrodancer OST | — | 42 (track:223–264) | **no** | The two alternate in-game soundtracks: A_Rival and FamilyJules7x remixes |

Every floor track carries its floor code in brackets [data]: `(1-1)`, `(3-2 Cold)`,
`(3-1 Hot … )`, `(4-3 Remix)`; bosses carry the boss name: `(King Conga)`,
`(Death Metal …)`, `(Deep Blues)`, `(Coral Riff)`, `(Dead Ringer)`,
`(Necrodancer Fight 1st/2nd Phase)`, `(Golden Lute Fight …)`.

### Structure

Fully derivable from titles ([data]) except zone names ([game]):

| Zone | Floors | Danny | Shopkeeper | A_Rival | FamilyJules7x |
|---|---|---|---|---|---|
| Lobby | — | 266, 291 (Filtered) | — | 223, 243 | 244, 264 |
| Tutorial / Training | — | 265, 267 | — | — | — |
| Zone 1 | 1-1 / 1-2 / 1-3 | 268 / 269 / 270 | 292 / 293 / 294 | 224 / 225 / 226 | 245 / 246 / 247 |
| Zone 2 | 2-1 / 2-2 / 2-3 | 272 / 273 / 274 | 295 / 296 / 297 | 228 / 229 / 230 | 249 / 250 / 251 |
| Zone 3 Cold | 3-1 / 3-2 / 3-3 | 276 / 278 / 280 | 298 / 300 / 302 | 232 / 234 / 236 | 253 / 255 / 257 |
| Zone 3 Hot | 3-1 / 3-2 / 3-3 | 277 / 279 / 281 | 299 / 301 / 303 | 233 / 235 / 237 | 254 / 256 / 258 |
| Zone 4 | 4-1 / 4-2 / 4-3 | 283 / 284 / 285 | 304 / 305 / 306 | 239 / 240 / 241 | 260 / 261 / 262 |
| Bosses | King Conga, Death Metal, Deep Blues, Coral Riff | 271, 275, 282, 286 | — | 227, 231, 238, 242 | 248, 252, 259, 263 |
| Final | Dead Ringer, Necrodancer ×2, Golden Lute | 287, 288, 289, 290 | — | — | — |

Remix titles differ from the originals ("Infernal Descent" vs "Disco Descent"),
so pairing must use the **floor code**, not the title.

### Views

- **Lead: Versions grid.** Rows = floors, columns = soundtrack (Danny,
  Shopkeeper, A_Rival, FamilyJules7x). Clicking a column plays the whole
  descent in that style; clicking a row plays one floor four ways. Zone 3 splits
  into a red half and a blue half.
- **Path (descent)** as the second view: zones stacked down, bosses as gates
  between zones.
- Skin: the disco checkerboard floor (alternating tiles), Cadence's red,
  heart-beat indicator. Ambience: tiles pulse on a fixed slow beat (BPM unknown
  per track; a fixed 120 or none). Off under reduced motion.
- Idea: Zone 5 and the *Amplified* DLC are not in the library; the grid should
  just show the zones it has.

---

## 8. Enter the Gungeon (copyright:8)

### What is there

**album:13 *ENTER THE GUNGEON OST*** (doseone, 38 tracks, `track:342`–`379`,
**no year**). Titles are ALL-CAPS phrases, nearly every floor has two songs
(one per half of the floor).

### Structure

Chambers going **down**, with secret floors branching off:

| Depth | Part | Kind | Tracks (role) | Confidence |
|---|---|---|---|---|
| 0 | The Breach | hub | 342 ENTER THE GUN, 354 the BREACH YAWNS, 370 the BREACH IN VICTORY, 371 ENTER THE GUNGEON (**title**) | [data]/[verify] |
| 1 | Keep of the Lead Lord | chamber | 343 LEAD LORDS KEEP, 355 WHAT the LEAD LORD REAP | [data] |
| 1.5 | Oubliette | secret floor | 350 OUBLIETTE STING, 363 FILTHY OUBLIETTE | [data] |
| 2 | Gungeon Proper | chamber | 344 GUNGEON UP GUNGEON DOWN, 373 DOWN DOWN DOWN DOWN | [verify] |
| 2.5 | Abbey of the True Gun | secret floor | 349 ABBEY OR DIE, 362 ABBEY BELLS YELL | [data] |
| 3 | Black Powder Mine | chamber | 346 BLACK POWDER STOMP, 358 BLACK POWDER MINE TIME | [data] |
| 4 | Hollow | chamber | 345 the HOLLOW HOWL, 357 the HOLLOW NEVER SLEEPS | [data] |
| 4.5 | R&G Dept. | secret floor | 351 OFFICE PARTY MASSACRE, 364 INTER OFFICE ANNIHILATION | [game] |
| 5 | Forge | chamber | 348 FORGE FIRE ROAR, 360 the FORGE FORGIVES YOU NOT, 379 HIGH DRAGUN DOTH COMETH (**final boss**) | [data]/[game] |
| 6 | Bullet Hell | chamber | 353 BULLET HELL YES, 366 BULLET HELL WILL EAT YOU ALL | [data] |
| — | Resourceful Rat | secret | 376 RATS IN THE MECH (**boss**), 372 QUESTION MARKS OF DEATH | [verify] |
| — | Everywhere | — | 347 SECRETS SECRETS SECRETS (**secret room**), 361 SHOP KEEP SUITE (**shop**), 368 BOSS BATTLE BEATING (**boss**), 369 BEHOLD the BOSS EATER, 356 DIE CUBULON DIE (**boss**), 374 WINCHESTERS METAL (**minigame**), 378 THE TINKERERS TOMB | [verify] |
| — | unplaced | — | 352/365 HULK…, 359 AIMLESS VOID AWAITS, 367 CADENCE and OX FOREVER, 375 REVENGE IS ROMANTIC, 377 FISTS FOR GUNS | [verify] (character "Pasts"? Hulk?) |

### Views

- **Lead: Path (descent) with side branches** for the secret floors
  (Oubliette off 1, Abbey off 2, R&G off 4). The same Path component as
  Hades, flipped.
- Skin: dungeon stone, brass shell-casing accent, the elevator as the
  header motif. Ambience: occasional falling shell casings (sparse). Keep the
  shouty uppercase titles as they are.
- Idea: "two songs per chamber" can show as A/B halves of one node.

---

## 9. Footprints of the Traveller (copyright:9): merge into Genshin

The copyright holds only **album:520 *Footprints of the Traveler, Vol. 4*** (2025,
9 tracks, `track:5199`–`5207`). Vol. 1 (album:505), Vol. 2 (album:506) and
Vol. 3 (album:507) are filed under **Genshin Impact** (checked `track:2374`,
`2375`, `2384`). The album aliases say "Genshin Impact - Footprints of the
Traveler". It is a Genshin series of event/character tracks, not a franchise.

Recommendation: no structure of its own. In Genshin, make it a **collection
part** "Footprints of the Traveler" with one child per volume (2022–2025), and
let the user decide whether to dissolve copyright:9. Note the spelling
"Traveller" (copyright) vs "Traveler" (albums).

---

## 10. Hades (copyright:10)

### What is there

**album:12 *Hades: Original Soundtrack*** (2020, Darren Korb, 30 tracks,
`track:307`–`336`). Credits are composer-only; vocalists (Ashley Barrett,
Masahiro Aoki, Daisuke Kurosawa) appear only in titles. Long tracks (many 7–9
minutes).

### Structure

The escape goes **up** from the House to the Surface:

| Order (up) | Part | Tracks (role) | Confidence |
|---|---|---|---|
| 0 | House of Hades | 307 No Escape (**title**), 308 The House of Hades (**hub**), 311 Lament of Orpheus, 329 (Underworld Mix) (**character**), 318 Primordial Chaos (**side realm**) | [data]/[game] |
| 1 | Tartarus | 309 Out of Tartarus, 310 Wretched Shades, 312 The Painful Way?, 320 Scourge of the Furies (**boss**) | [data]/[verify] |
| 2 | Asphodel | 314 Through Asphodel, 323 River of Flame, 319 The Bloodless, 315 Good Riddance (Eurydice Solo) (**character**) | [data]/[verify] |
| 3 | Elysium | 322 Field of Souls, 325 Rage of the Myrmidons, 326 The Exalted, 328 The King and the Bull (**boss**) | [verify] |
| 4 | Temple of Styx | 317 Mouth of Styx, 330 Gates of Hell? | [data]/[verify] |
| 5 | Final battle | 331 God of the Dead (**boss**) | [game] |
| 6 | The Surface | 333 On the Coast | [game] |
| — | Shop / Charon | 316 Final Expense (**shop**), 332 Final Expense (Payback Mix) (**boss**) | [game] |
| — | Ending / credits | 334 In the Blood, 336 Good Riddance, 335 The Unseen Ones, 321 Hymn to Zagreus, 324 Death and I, 327 Last Words, 313 From Olympus | [verify] |

Variants [data]: 311 ↔ 329 Lament of Orpheus (Underworld Mix); 316 ↔ 332
Final Expense (Payback Mix); 315 ↔ 336 Good Riddance (Eurydice solo vs duet).

### Views

- **Lead: Path (ascent).** Four realms stacked, boss gates between them, the
  House at the bottom and the Surface above the top in a different colour (the
  only daylight).
- Skin: deep red/black with a green Styx accent per realm; realm colours
  (Tartarus red, Asphodel orange lava, Elysium green-gold, Styx sickly green).
  Ambience: **rising embers**; under reduced motion a static ember glow.
- Idea: the run metaphor. A "Escape attempt" play button that queues one track
  per realm bottom-to-top, ending on the Surface song.

---

## 11. Pikselhjerte (copyright:11): Versions only

**album:21 *Pikselhjerte OST*** (2020, 13 tracks, `track:513`–`525`). Album artist
Kubbi, but 10 of 13 tracks are by **faRk** (Kubbi did 3 remixes). It is
essentially **one theme in six versions** plus jingles:

- Theme: 518 Pikselhjerte theme, 513 (Kubbi Remix), 521 (Teaser version), 523
  (Orchestral Bonus), 524 (Orchestral Version), 525 (Game Boy Version).
- Iris memory dump: 517 ↔ 515 (Kubbi Remix).
- Jingles / in-game: 516 Kindergarten logo (studio jingle, 4 s), 519
  Eventyrrobot, 520 Skogens Vals, 522 Slosskamp (**battle**), 514 Outro
  (**credits**).

Minimal treatment: a **Versions wheel** for the theme (six spokes, labelled by
version) with the other songs listed under it. Pixel-heart icon, Game Boy green
palette as the skin. No parts needed beyond that.

---

## 12. Intravenous (copyright:12)

### What is there

| Album | Year | Tracks | What |
|---|---|---|---|
| album:397 Intravenous 2 - Original Soundtrack (IV1 Remaster) | 2025 | 7 (track:4803–4809) | Remasters/VIPs of Intravenous 1 music |
| album:398 Intravenous 2 - Original Soundtrack | 2025 | 19 (track:4810–4828) | Intravenous 2 (Xtrullor); last 5 are VIPs |

### Structure

Two games as parts ([data] from album title):

- **Intravenous (game 1)**: 4803 Revenge, 4804 Vex, 4805–4809 (VIP).
- **Intravenous 2**: 4810–4823 (one per mission? Collateral, Sabotage,
  Initiation, Weave, Pablo, Knockout, Precinct, Night Club, Lumen, Sly, Recon,
  Kidnap, Two Minds, Target), then VIPs 4824–4828.

[verify] whether the VIPs on album:398 (Cloak & Stagger, Elusion, Kerfuffle,
Retribution, Woe) are reworks of Intravenous 1 tracks; if so they belong to the
game-1 part too (multi-membership). `(VIP)` → variant kind "VIP", [data].

### Views

Chapters (two games), with a VIP toggle. Skin: dark tactical blue with a red
"detected" accent; ambience: none, or a slow vignette pulse. Not worth a map.

---

## 13. Hollow Knight (copyright:13)

### What is there

| Album | Year | Tracks | Filed? |
|---|---|---|---|
| album:18 Hollow Knight (Original Soundtrack) | 2017 | 26 (track:419–444) | yes (per track) |
| album:19 Hollow Knight: Gods & Nightmares | 2018 | 15 (track:445–459) | **no** |
| album:20 Hollow Knight: Silksong (Original Soundtrack) | 2025 | 53 (track:460–512) | yes (per track) |

Christopher Larkin throughout. Titles are almost all **area or boss names**,
which makes this the best map candidate in the library.

### Structure

```
Hollow Knight (game, 2017)          Map: Hallownest (descent towards the Abyss)
  Hallownest
    Dirtmouth ............. 428 Enter Hallownest (title), 424 Dirtmouth (area)
    Forgotten Crossroads .. 421 Crossroads (area), 429 False Knight (boss)
    Greenpath ............. 431 Greenpath (area), 433 Hornet (boss)
    Fungal Wastes ......... 430 Fungal Wastes (area), 435 Mantis Lords (boss, Mantis Village)
    City of Tears ......... 420 City of Tears (area), 442 Soul Sanctum (sub-area), 423 Decisive Battle (boss, generic)
    Royal Waterways ....... 427 Dung Defender (boss)
    Crystal Peak .......... 422 Crystal Peak (area)
    Resting Grounds ....... 440 Resting Grounds (area)
    Queen's Gardens ....... 437 Queen's Gardens (area), 443 The White Lady (event)
    Kingdom's Edge ........ 434 Kingdom's Edge (area), 433 Hornet (boss, second fight)
    Ancient Basin ......... 419 Broken Vessel (boss)
    Deepnest .............. 436 Nosk (boss)
    Black Egg Temple ...... 441 Sealed Vessel (final boss), 438 Radiance (true final boss)
    The Dream ............. 426 Dream, 425 Dream Battle, 444 White Palace (area)
  Ending .................. 432 Hollow Knight (credits)
  (unplaced) .............. 439 Reflection  [verify]
Gods & Nightmares (DLC, 2018, album:19)
  The Grimm Troupe ........ 453 Nightmare Lantern (Interlude), 457 The Grimm Troupe, 452 Nightmare King (boss)
  Lifeblood / The Hive .... 451 Hive Knight (boss)
  Hidden Dreams ........... 459 White Defender (boss, Royal Waterways), 446 Dreamers
  Godmaster / Godhome ..... 448 Godhome (hub), 449 Gods & Glory, 456 Sisters of Battle, 450 Haunted Foes,
                            447 Furious Gods, 455 Pure Vessel (boss), 454 Pale Court, 445 Daughter of Hallownest
  (unplaced) .............. 458 Truth, Beauty and Hatred  [verify]
Silksong (game, 2025)               Path: Pharloom (ascent to the Citadel), or Map
  Pharloom
    title ................. 460 Enter Pharloom
    Moss Grotto ........... 461 Moss Grotto, 462 Strive
    Bone Bottom ........... 463
    The Marrow ............ 464, 465 Bell Beast (boss)
    Deep Docks ............ 467, 468 Lace (boss)
    Far Fields ............ 469, 470 Fourth Chorus (boss)
    Greymoor .............. 471
    Bellhart .............. 473, 474 Widow (boss)
    Shellwood ............. 475, 476 Sister Splinter (boss)
    Hunter's March ........ 477 Hunter's Trail
    Sinner's Road ......... 478
    Bilewater ............. 480
    The Mist .............. 481, 482 Phantom (boss)
    The Slab .............. 483, 484 Red Maiden?
    Mount Fay ............. 485
    Blasted Steps ......... 486, 487 Last Judge (boss)
    The Citadel ........... 488 Underworks, 489 Choral Chambers, 490 Songclave, 491 Cogwork Dancers (boss),
                            492 Cogwork Core, 493 Whispering Vaults, 494 Trobbio (boss), 495 High Halls, 496 The Choir
    Sands of Karak ........ 502, 503 Crust King Khann (boss)
    Lost Verdania ......... 504, 505 Clover Dancers (boss)
    Fleatopia ............. 506
    The Abyss ............. 509 Last Dive, 510 Lost Lace (boss), 511 Sister of the Void
  generic ................. 466 Repose (bench/rest), 472 Incisive Battle (boss, generic), 479 Cut Through
  story ................... 497 Awakening, 498 Dark Descent, 499 Reprieve, 508 Red Memory, 507 Tormented Trobbio (boss)
  other bosses ............ 500 Nyleth, 501 Skarrsinger Karmelita
  ending .................. 512 Silksong
```

Confidence: Hollow Knight areas and bosses [game], confident except 439
Reflection and the second Hornet fight placement. Gods & Nightmares DLC grouping
[game] for Grimm Troupe and Godmaster; [verify] Truth, Beauty and Hatred, Pale
Court and Daughter of Hallownest. Silksong: area names that equal track titles
are [data]; boss-to-area placement and the "story" group are [verify] (the
game is new and my knowledge of it is thin).

Multi-membership: Hornet (433) in Greenpath and Kingdom's Edge; Decisive Battle
(423) for several bosses; White Defender (459) is both DLC and Royal Waterways.

Cross-game echoes (a thread or variant kind "echo"): 428 Enter Hallownest ↔ 460
Enter Pharloom; 423 Decisive Battle ↔ 472 Incisive Battle; 433 Hornet → Hornet as
Silksong's protagonist.

### Views

- **Lead: Map.** Hallownest map (game art from the user) with pins per area;
  boss tracks as smaller pins inside their area; the playing area glows. A
  second map for Pharloom. The Godhome DLC as a separate "pantheon" card rather
  than map pins.
- **Path** suits Silksong well (Pharloom is a climb to the Citadel and a final
  dive into the Abyss).
- **Bosses gallery** (see cross-cutting): Godhome is literally a boss rush;
  Hollow Knight has ~25 boss tracks across both games.
- Skin: Hallownest: ink black, pale white accent, soft blue for the Dream.
  Ambience: **drifting spores / infection orange** in Fungal Wastes,
  **rain** in City of Tears (the area's identity), **dust motes** elsewhere:
  the ambience can follow the playing track's area. Silksong: red thread and
  a warmer palette, falling silk strands.

---

## 14. Shogun Showdown (copyright:14)

### What is there

**album:57 *Shogun Showdown OST*** (20 tracks, `track:785`–`804`, Oscar di
Mondogemello; album artist "Unknown artist", **no year**). Titles are almost
all location names.

### Structure

| Part | Kind | Tracks (role) | Confidence |
|---|---|---|---|
| Prologue | event | 785 Prologue | [data] |
| Locations | location | 786 Bamboo Grove, 787 Hibiku Wastelands, 788 Whispering Caves, 789 Moonlit Port, 792 Spirit Gateway, 793 Hot Springs, 794 Hideyoshi Keep, 796 Forsaken Ground, 797 Theatre of Illusions, 798 Ieyasu Garden, 800 Nobunaga Fortress, 801 Shogun Castle, 803 Crimson Shrine | [data] |
| Battles | — | 790 Tatakai (**battle**), 795 Fushokuno Tatakai (**battle**, corrupted) | [data]/[verify] |
| Bosses | — | 791 The Astronomer, 799 Daimyo, 802 Shogun Showdown (**final boss**) | [verify] |
| Epilogue | event | 804 Epilogue | [data] |

The run is a road with a choice of two locations at each step, ending at the
Shogun's castle. [verify] which locations sit at which step; album order is a
plausible start.

### Views

**Path (forward, with forks)**: a horizontal road, two-way forks, Shogun Castle
at the end. Small, but it looks deliberate. Skin: ink-wash paper, red
lacquer accent; ambience: falling maple leaves. Crimson Shrine (803) and
Fushokuno Tatakai suggest an alternative "corrupted" route: a red branch.

---

## 15. Genshin Impact (copyright:15): short take only

1409 tracks, 39 albums (plus Footprints Vols. 1–3 already filed here).

- **Lead: Map** of Teyvat: one region per nation (Mondstadt, Liyue, Inazuma,
  Sumeru, Fontaine, Natlan, …), each with sub-areas; this is the franchise the
  Map view should be designed for at scale (hundreds of pins → clustering).
- **Timeline** by game version (1.0 … 5.x) and events; Footprints of the
  Traveler as an "Events" lane.
- **Cast**: character demo / story teaser tracks are "theme of" a character,
  grouped by nation and element (the element colours are a ready-made accent
  set).
- Skin per region (Mondstadt wind-green, Liyue gold, Inazuma violet, …) rather
  than one for the whole franchise: an argument for **skins on parts**, not only
  on the copyright.

---

## 16. Rain World (copyright:16)

### What is there

Filed per track; all James Primate (+ Downpour and Watcher co-composers):

| Album | Year | Tracks | Refs | Notes |
|---|---|---|---|---|
| album:465 Songs and Rhythms | 2019 | 40 | 5492–5531 | Themes I–IV, 8 threat tracks |
| album:468 Ambients and Instrumentals | 2019 | 37 | 5599–5635 | ELSE I–VII; overlaps 465 |
| album:467 Alphas, Gems and Junk | 2019 | 31 | 5568–5598 | `RW_NN` working titles, Theme V |
| album:469 Downpour (OST) | 2023 | 53 | 5636–5688 | 6 composers credited per track |
| album:470 The Watcher (OST) | 2025 | 68 | 5689–5756 | all 7 composers on every track |

### Structure

Rain World's world is a **graph of regions joined by gates**, shared between
campaigns. Build regions once and let campaigns reference them:

```
Rain World (2017 game; OST 2019)           campaign
Downpour (2023 DLC)                         campaign (5 new slugcats)
The Watcher (2025 DLC)                      campaign
Regions (multi-member: a region can belong to several campaigns)
```

Threat music, one per region, [data] from `Threat - <Region>`:

| Region | Threat track | Campaign | Other tracks tied to the region |
|---|---|---|---|
| Outskirts | 5495 | base | 5494 Urban Jungle? [verify] |
| Industrial Complex | 5498 Threat - Heavy Industrial | base | — |
| Garbage Wastes | 5502 | base | 5501 Garbage Worms [data] |
| Shoreline | 5504 | base | 5503 The Coast [data], 5595 RW_53 - Leviathan Cave [verify] |
| Five Pebbles (Superstructure) | 5511 Threat - Superstructure | base | iterator: 5618 Speaking Systems [verify] |
| Chimney Canopy | 5516 | base | — |
| Sky Islands | 5519 | base | 5582 RW_24 - Sky Islands [data] |
| Farm Arrays | 5522 | base | — |
| Waterfront Complex | 5660 | Downpour | — |
| Metropolis | 5639 (Day), 5640 (Night) | Downpour | day/night variant pair |
| Pipeyard | 5641 Threat - Pipe Yard | Downpour | — |
| Outer Expanse | 5667 | Downpour | — |
| Looks to the Moon | 5650 | Downpour | 5649 Reflection of the Moon [verify] |
| Rubicon | 5652 (Unused) | Downpour | role **unused** |
| Silent Construct | — | Downpour | 5622 Silent Construct (on a 2019 album!) [verify] |
| Stormy Coast | 5693 | Watcher | |
| Coral Caves | 5695 | Watcher | |
| Pillar Grove | 5699 | Watcher | |
| Aether Ridge | 5701 | Watcher | |
| Rusted Lands | 5706 | Watcher | |
| Fetid Glen | 5709 | Watcher | |
| Badlands | 5714 | Watcher | |
| Sunlit Cove | 5717 | Watcher | |
| Torrid Desert | 5720 | Watcher | |
| Rotted Regions | 5724 | Watcher | |
| The Surface | 5732 | Watcher | |
| Signal Spires | 5736 | Watcher | |
| Desolate Tract | 5741 | Watcher | |
| Shattered Terrace | 5745 | Watcher | 5746 Terrace Vision [data] |

[game] Heavy Industrial = Industrial Complex and Superstructure = Five Pebbles
(region code SS) — fairly sure. Most non-threat tracks in Rain World play as
random region music; their region is in the game's files, not in my head, so
[verify] all region placements beyond the table.

Ordered "themes" [data]: 5492 Sundown (Theme I), 5506 Moondown (Theme II), 5513
Random Gods (Theme III), 5529 Deep Light (Theme IV), 5598 Theme V - Credits;
plus Downpour 5656 Downpour / 5677 Outro Theme and Watcher 5689 Childhood's End
/ 5756 Childhood's End Reprise. A "Themes" thread in roman-numeral order.

Families [data]: ELSE I–VII (5627–5633, also 5526, 5527 on 465) + 5659 New Else
VIII; Speaking Systems 5618 → SpeakingSystems II/III 5749/5750; Spinning Top
5730 ↔ Reprise 5731; RippleSpace I 5747.

Duplicates across the two 2019 albums (same piece, different file): Dripping
Time 5500/5612, Stargazer 5514/5623, Pulse 5528/5626, ELSE I 5526/5627, ELSE
VI 5527/5632, Unseen Lands 5530/5635, Moondown (Theme II) 5506 / Moondown 5609.

### Views

- **Lead: Map as an auto-drawn node graph.** Regions are nodes, gates are
  edges; a region lights up when its threat or ambient track plays. Rain World's
  own in-game map is already a node diagram, so an auto-drawn graph *looks
  right* even without art; a user picture can come later.
- Campaign filter (base / Downpour / Watcher) dims regions not in that
  campaign.
- Skin: muted greys, a single neon accent (Five Pebbles purple / Moon blue),
  karma-symbol glyphs as part icons. Ambience: **rain whose intensity follows
  the playing track's progress** (the rain cycle: calm at the start, downpour
  near the end, then a "shelter" pause). Reduced motion: a static rain texture
  and a progress-coloured sky.
- Idea: threat tracks are dynamic in the game (layered to danger). A "Threats"
  quick filter playing only the 29 threat tracks is a strong, cheap feature.

---

## 17. Cross-cutting

### (a) What the data model needs

**Part** (one tree per copyright):

| Field | Why | Example |
|---|---|---|
| `id`, `copyrightId`, `parentId` | the tree | Hallownest → Greenpath |
| `kind` | drives icon, default view, wording | see list below |
| `name`, aliases | display, search | "Industrial Complex" alias "Heavy Industrial" |
| `order` | manual order among siblings | Celeste chapters |
| `releaseDate` (partial: year or year-month) | Timeline release order | DAL S1 2013 |
| `storyOrder` (separate number) | Timeline story order | DAL film between S2 and S3 |
| `depth` / `altitude` (signed number, unit optional) | Path spacing; up vs down | Gungeon −1…−6, Celeste metres |
| `pictureId` | card art | |
| `mapPictureId` (on a parent) | Map background for its children | Hallownest map |
| `mapPosition` (x,y in 0–1 of the parent's map; optional polygon) | pins / regions | |
| `edges` to other parts (directed or not, optional label) | node graph and forks | Rain World gates, Shogun forks, Gungeon secret branches |
| `official` (bool) | fan works shown apart | Strawberry Jam |
| `accent`, `skin` (optional, inheritable) | per-region skins | Genshin nations |
| `notes` (markdown) | as elsewhere | |
| `source` (`user` / `auto` + rule id) | so rules never overwrite hand edits | |

Part kinds seen in this library: `game`, `dlc`, `campaign`, `season`,
`movie`, `collection` (character songs, games shelf, Footprints), `act`,
`chapter`, `region`, `area`, `sub-area`, `zone`, `floor`, `secret-floor`,
`lobby`/`tier`, `level`, `mode` (BONEWORKS arena, sandbox), `hub`, `realm`.
Keep `kind` an open string with a known list for icons.

**Track membership** (`partId`, `trackId`, `role`, `order`, `note`):

Roles seen: `title`/`menu`, `hub`, `area` (theme), `ambient`, `threat`, `battle`
(generic), `boss`, `final boss`, `miniboss`, `chase`, `event`/`cutscene`,
`shop`, `secret`, `camp`/`rest`, `minigame`, `lobby`, `tutorial`, `credits`/
`ending` (game), `opening`, `ending` (anime), `insert`, `theme` (film),
`coupling`, `character song`, `character theme`, `score`, `bonus`, `unused`,
`teaser`, `jingle`. Again an open string with a known list.

**Subject ("theme of")**: an optional link from a membership (or the track) to
an artist (character, boss as character) meaning "this track is about X", not
"X performs it". Needed for Clair Obscur (13 character themes), Hollow Knight
bosses, Genshin character demos, DAL's Mayuri cue. It must not feed the
performer credits or the character's "songs" count.

**Multi-membership**: required (Hornet, Decisive Battle, White Defender,
Rain World regions shared by campaigns, Intravenous VIPs). The same track in
two parts with different roles is normal.

**Variant groups**: a group of tracks with a `kind` per member relative to a
base (`remix`, `version`, `shopkeeper`, `music box`, `piano`, `night`, `day`,
`hot`/`cold`, `VIP`, `filtered`, `heart-side mix`, `reprise`, `synth`,
`teaser`, `orchestral`, `duplicate release`, `echo` (cross-game)). Groups cross
albums (NecroDancer, Rain World) and copyrights should not matter. A looser
**thread** (leitmotif family: "Une vie à …", ELSE I–VIII, Themes I–V) can be the
same table with `kind = thread` and an order.

**Dates**: partial dates; release order and story order as two independent
sorts; a part without a date sorts by `order`.

**Copyright-level gaps found**: a track belongs to at most one copyright today.
That is fine for this library, but Footprints shows the need for **sub-series
inside a franchise** (a `collection` part) rather than a second copyright.

**Automatic rules** (each produces suggestions with `source = auto`, which the
user or Claude confirms; never overwrites `user` rows):

| Rule | Lights up |
|---|---|
| album → part (kind from title: "Act I", "Vol. 2", DLC names; disc number) | Clair Obscur, Celeste SJ, HK, Rain World, Intravenous, DAL |
| `Threat - <Region>` → region part + role `threat` | Rain World (29) |
| `(n-m[ Hot|Cold])` → zone/floor part, pairing key | NecroDancer (84) |
| `<Area> - <Subtitle>` → area part | Clair Obscur |
| album alias "Opening/Ending Theme" + season → season part + role | DAL |
| suffix → variant kind: `(Bonus)`, `(VIP)`, `(Music Box)`, `(Piano)`, `(… Mix)`, `(… Remix)`, `(… Version)`, `with Shopkeeper`, `Filtered`, `Reprise`, `(Unused)`, `(Day)/(Night)`, `Dark` | most franchises |
| `(Theme I…V)` → thread order | Rain World |
| performer is a character → role `character song` | Madoka, DAL |
| same title (normalised) on two albums of one copyright → `duplicate release` | Rain World, DAL |

### (b) View types: confirmed, add, drop

| View | Verdict | Franchises |
|---|---|---|
| **Chapters** | Confirm; the universal fallback | everything; lead for Clair Obscur (first), BONEWORKS, Intravenous |
| **Path** | Confirm, and widen: up, down, **forward with forks**, side branches, A/B halves per node | Celeste, Hades, Gungeon, NecroDancer, Silksong, Shogun Showdown, Strawberry Jam |
| **Map** | Confirm; build **node-graph first** (no art needed), picture pins second; clustering for Genshin | Rain World, Hollow Knight, Silksong, Clair Obscur, Genshin |
| **Broadcast** | Confirm but generalise to "Seasons": cards per part with role slots; works for anime and for films/games shelves | DAL, Madoka |
| **Timeline** | Downgrade to a **toggle** (date axis, release/story) on Chapters/Broadcast; few franchises have enough dates to justify a separate view | DAL, Madoka, Genshin, HK (2017/18/25), Rain World |
| **Versions** (new) | Add; grid of base × variant kind, or wheel for one theme | NecroDancer (lead), Pikselhjerte, Clair Obscur, Rain World, Celeste, Intravenous, BONEWORKS |
| **Cast** (new) | Add; one tile per character with VA, parts, songs and themes | DAL, Madoka, Clair Obscur, Genshin |
| **Bosses** (new, cheap) | Add as a filter/gallery over role = boss | HK (Godhome), Silksong, Gungeon, NecroDancer, Hades, Clair Obscur |

### (c) Data problems noticed in passing (not fixed)

Filing:

- **album:19 Hollow Knight: Gods & Nightmares** (15 tracks) is not filed to
  Hollow Knight; its album artist is "Unknown artist".
- **album:10 Crypt of the Necrodancer OST** (A_Rival / FamilyJules7x remixes,
  42 tracks) is not filed to NecroDancer; it also has the same title as
  album:11, "Unknown artist", no year, no track numbers, no picture.
- **Footprints of the Traveller** (copyright:9) has only Vol. 4 (album:520);
  Vols. 1–3 (album:505–507) are in Genshin. Spelling "Traveller" vs
  "Traveler".
- Celeste, Hollow Knight, Rain World, Hades, Gungeon, NecroDancer, BONEWORKS
  albums are filed per track only (`copyrights: []` at album level), so
  `albumCount` reads 0.

Credits:

- album:18 Hollow Knight OST: no composer credits (the other two HK albums
  have them).
- album:150 Celeste OST and album:12 Hades: Lena Raine / Darren Korb have only
  one role each (Celeste: main artist, no composer; Hades: composer, no main
  artist).
- Featured performers only in titles, not credits: Hades (Ashley Barrett,
  Masahiro Aoki, Daisuke Kurosawa), BONEWORKS (Tim Na, Hadrian McQuaig,
  Jonathan LaMarche), NecroDancer album:11 ("feat. FamilyJules7x",
  "feat. Shopkeeper"), Boomerang Fu ("feat. …").
- **Boomerang Fu**: artist "Paul Kopetko & Zorsy & Marskye" is one unsplit
  artist.
- **Pikselhjerte**: album artist Kubbi, but 10/13 tracks are by faRk.
- **Shogun Showdown** album:57: album artist "Unknown artist" (tracks are by
  Oscar di Mondogemello); no year.
- **Rain World: The Watcher** album:470: all 7 composers credited on every track
  (album credit copied down).
- **Clair Obscur**: composer credits missing on ~30 tracks (e.g. 83, 85, 86, 91,
  93, 99, 105, 106, 109, 113, 114, 125, 128, 134, 149, 159, 160, 171, 172, 179,
  180, 191, 192, 195, 198, 210, 213, 217, 220); Alice Duport-Percier is credited as
  main artist where she is the vocalist.
- **Madoka**: track:6008 And I'm Home credits Sayaka only ([verify] Sayaka &
  Kyoko duet; Kyoko is not a character in the library). Name order is mixed:
  "Akemi Homura" and "Kajiura Yuki" family-first, others given-first.
- **Date a Live**: Shido's creditedAs is "五河士道 CV:島_信長" (track:6066), an
  underscore where 﨑 should be (島﨑信長), likely an encoding loss. sweet ARMS
  creditedAs "sweet ARMS 野水伊織" mashes the group and a member. 坂部剛 (Go
  Sakabe) has no romanised name. album:527 and album:528 have album artist
  "Unknown artist".

Titles and numbering:

- album:7 Clair Obscur Act I: two tracks numbered 35 (track:103 "Bonzaie
  Clairing", track:104 "Lake"), none numbered 36. "Bonzaie Clairing" spelling
  [verify]. Act III "Our Drafts Collides" (possibly official).
- album:525 romanisation alias "Eding Theme" (Ending).
- album:529 Date a Live Best Selection: track numbers 1, 4–15 (2 and 3
  missing).
- Rain World: "Reseach" (track:5700, Research); "SpeakingSystems II/III" vs
  "Speaking Systems"; "All Thats Left" (5520); "Breathing Hyometer" (5672,
  Hygrometer? [verify]).
- Missing years: album:10, album:13 (Gungeon), album:57 (Shogun Showdown).
- Intravenous: album:397 is named "Intravenous 2 - … (IV1 Remaster)" though it
  holds Intravenous 1 music.

Duplicates (same song, different files): DAL Go☆サマーガール 6026/6078,
Invisible Date 6051/6077, Date a Live 6047/6069 (different scripts); Rain World
seven pairs between album:465 and album:468 (listed in §16).

### (d) Suggested build order

1. **Parts + memberships + roles, with the album → part rule, and the Chapters
   view.** Every franchise gets a non-trivial view on day one (acts, volumes,
   games, seasons), and it is the base everything else reads.
2. **Variant groups + suffix rules + Versions view.** Mostly automatic; lights
   up NecroDancer, Pikselhjerte, Clair Obscur, Rain World, Celeste, Intravenous,
   BONEWORKS. Fix NecroDancer's filing first (album:10).
3. **Path** (up/down/forks, branches, A/B halves). Seven franchises: Celeste,
   Hades, Gungeon, NecroDancer, Silksong, Shogun Showdown, Strawberry Jam. Needs
   only `order` + `depth` + optional edges.
4. **Seasons (Broadcast) + Cast + the "theme of" subject link.** DAL, Madoka,
   then Clair Obscur's characters and Genshin's characters.
5. **Map**: node graph from `edges` first (Rain World needs no art), then
   picture + pins (Hollow Knight, Silksong, Clair Obscur, Genshin), clustering
   last.
6. **Timeline toggle** and **Bosses** filter (both cheap once roles and dates
   exist).
7. **Skins and ambience** (accent, background, rain / snow / spores / embers /
   petals, reduced-motion fallbacks), including area-following ambience for
   Hollow Knight and progress-following rain for Rain World.

Franchises not worth structure beyond step 1–2: Boomerang Fu (menu card),
Pikselhjerte (versions wheel), Footprints (merge into Genshin).
