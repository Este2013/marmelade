# Genshin Impact library survey (read-only, 2026-12-02)

Proposal only. Nothing was created or edited. Method: `find`, `get_album` (tracklists read in full for the 21 albums marked "read"), `get_track`, `get_artist`/`get_copyright`, plus my own Genshin knowledge. Anything marked **(unsure)** is a guess; confidence tags **H / M / L** are on character mappings. The web (Fandom, biligame) did not yield a character-to-track list: Fandom returned 402, biligame's page was for another album.

## 0. Headline facts

- 40 albums sit under HOYO-MiX (artist:272, 1620 tracks) and Yu-Peng Chen (artist:276, 7 of them, shared with HOYO-MiX as co-credit). All 40 are Genshin-related; none is a different franchise.
- copyright:15 has **1409** tracks, so **211 Genshin tracks are not in the franchise**. Arithmetic matches exactly: 456 (30) + 457 (9) + 200 (5) + 521 (97) + 453 (2) + 520 (9, sits in copyright:9 "Footprints of the Traveller" instead) + 455 (59, Shimmering Voyage Vol. 5, **inferred, not sampled**) = 211. Sampled first tracks confirmed 456, 457, 200, 521, 453 have no franchise and 520 is in copyright:9; 455 was not sampled.
- Franchise assignment is per track. `get_album` shows `copyrights: []` on every album and `get_copyright` reports `albumCount: 0`, so the Map/Timeline views must not rely on album-level franchise.
- 0 characters exist; none of the ~30 character names searched exists as any kind of artist (see section 4).

## 1. Albums

Types: region = area OST; battle = Shimmering Voyage (battle/boss); char = Stellar Moments (character demo themes); story = Footprints of the Traveler (arrangement/story highlight albums, **unsure** of exact nature); song = trailer/anthem single; event = event OST; launch = launch highlights. Versions are approximate **(unsure)** unless stated.

| Ref | Title | Year | Trk | Type | Nation / sub-area | Version | In franchise |
|---|---|---|---|---|---|---|---|
| album:231 | The Wind and the Star Traveler | 2020 | 15 | launch (main theme, Dvalin, Mondstadt) | Mondstadt (+ main theme) | 1.0 | yes |
| album:502 | City of Winds and Idylls | 2020 | 63 | region | Mondstadt | 1.0 | yes |
| album:511 | Jade Moon Upon a Sea of Clouds | 2020 | 69 | region | Liyue | 1.0 | yes |
| album:232 | Vortex of Legends | 2021 | 17 | region | Mondstadt / Dragonspine (read: "Snow-Buried Tales", "Chattering Snowflakes", "Finale of the Snowtomb") | 1.2 | yes |
| album:219 | Realm of Tranquil Eternity | 2021 | 62 | region | Inazuma | 2.0 | yes |
| album:510 | Islands of the Lost and Forgotten | 2022 | 60 | region | Inazuma / Enkanomiya (unsure; may also hold Watatsumi) | 2.4 (unsure) | yes |
| album:216 | Millelith's Watch | 2022 | 40 | region | Liyue / The Chasm (read: "Wordless Cliffs", "Lithic Oath", "Dreaming Earth") | 2.6 (unsure) | yes |
| album:508 | Forest of Jnana and Vidya | 2022 | 100 | region | Sumeru / rainforest | 3.0 | yes |
| album:517 | The Unfathomable Sand Dunes | 2023 | 108 | region | Sumeru / Desert of Hadramaveth (read) | 3.1-3.4 (unsure) | yes |
| album:509 | Fountain of Belleau | 2023 | 96 | region | Fontaine | 4.0 | yes |
| album:515 | Pelagic Primaevality | 2024 | 68 | region | Fontaine (sea / later areas; unread, unsure) | 4.x | yes |
| album:501 | Cantus Aeternus | 2024 | 39 | region | Fontaine / Remuria (Latin/Italian titles, "Harmonious Capitolium", Requiem sequence; read) | 4.x (unsure) | yes |
| album:512 | Jadeite Redolence | 2024 | 54 | region | Liyue / Chenyu Vale (unread, unsure) | 4.4 (unsure) | yes |
| album:514 | Land of Tleyaoyotl | 2024 | 78 | region | Natlan (unread) | 5.0 | yes |
| album:504 | Eternal Sun, Eternal Want | 2024 | 53 | region | Natlan (read: "Cloud of Thirteen Katuns", "Malinalco's Dusk", "Tanyolche's Memories", Swahili title) | 5.0 | yes |
| album:516 | Radiance Aflame | 2025 | 58 | region | Natlan (read: "The Dream That Was Tollan", "Kukulkan's Deceit", "Land of Primal Flame") | 5.x | yes |
| album:521 | Outside It Is Growing Dark | 2025 | 97 | region | Nod-Krai / Snezhnaya (read: "Nod-Krai" feat. AURORA, "Lullaby of the New Moon", Finnish/Polish/Russian titles) | 6.0 | **no** |
| album:221 | The Shimmering Voyage | 2021 | 68 | battle | all nations to date | 1.x-2.0 | yes |
| album:222 | The Shimmering Voyage, Vol. 2 | 2022 | 57 | battle | 2.x | 2.x | yes |
| album:223 | The Shimmering Voyage, Vol. 3 | 2023 | 68 | battle | 3.x | 3.x | yes |
| album:224 | The Shimmering Voyage, Vol. 4 | 2024 | 67 | battle | 4.x | 4.x | yes |
| album:455 | The Shimmering Voyage Vol. 5 | 2025 | 59 | battle | 5.x | 5.x | **no (inferred)** |
| album:225 | The Stellar Moments | 2021 | 17 | char | - | 1.x-2.x | yes |
| album:226 | The Stellar Moments Vol. 2 | 2022 | 21 | char | - | 2.x | yes |
| album:227 | The Stellar Moments, Vol. 3 | 2023 | 26 | char | - | 3.x | yes |
| album:228 | The Stellar Moments, Vol. 4 | 2024 | 26 | char | - | 4.x | yes |
| album:229 | The Stellar Moments, Vol. 5 (Character Theme Original Soundtrack) | 2025 | 32 | char | - | 4.x-5.x | yes |
| album:456 | The Stellar Moments, Vol. 6 | 2026 | 30 | char | - | 5.x-6.x | **no** |
| album:505 | Footprints of the Traveler | 2022 | 15 | story | Mondstadt/Liyue/Inazuma highlights (unsure) | 1.x-2.x | yes |
| album:506 | Footprints of the Traveler Vol. 2 | 2023 | 9 | story | Sumeru + TCG ("Duel! The Summoners' Summit!") (unsure) | 3.x | yes |
| album:507 | Footprints of the Traveler Vol. 3 | 2024 | 9 | story | Fontaine (unsure) | 4.x | yes |
| album:520 | Footprints of the Traveler, Vol. 4 | 2025 | 9 | story | Natlan (unsure) | 5.x | **copyright:9** instead |
| album:500 | Blazing Heart (Mavuika's Character Trailer Song) | 2025 | 5 | song (char trailer) | Natlan / Mavuika; 4 vocal versions + instrumental | 5.x | yes (first track) |
| album:453 | Star Odyssey (Skirk's Character Trailer Song) | 2025 | 2 | song (char trailer) | Skirk (nation unsure) | 5.x | **no** |
| album:454 | The Long Way Home (5th Anniversary Theme Song) | 2025 | 3 | song (anniversary) | - | 5.x | yes |
| album:530 | Emberfire | 2024 | 2 | song (trailer, Natlan-themed, unsure) | Natlan | 5.0 | yes |
| album:220 | The Road Not Taken | 2024 | 2 | song (animated short, Aimer) | - | 4.x | yes |
| album:513 | La vaguelette | 2023 | 2 | song (Fontaine trailer, Cecilia Cara) | Fontaine | 4.0 | yes |
| album:200 | 原神-青灯玉砚 Azure Lantern, Jade Inkstone | 2025 | 5 | event (Lantern Rite, Liyue; includes Rime of the Ancient Bargeman III + instrumental) | Liyue | 5.x (unsure) | **no** |
| album:457 | When Lanterns Echo the Moon | 2026 | 9 | event (Lantern Rite 2026?, unsure; could be Nod-Krai) | Liyue? (unsure) | 6.x (unsure) | **no** |

Counts by type: region 16, battle 5, char 6, story 4, song 6, launch 1, event 2 = 40.

### Sub-area groupings from tracklists

Sumeru Sand Dunes (album:517): disc 1 = track:3520-3571 (Desert/ Gurabad/ Aaru / Khvarena-themed exploration, 52 tracks); disc 2 = track:3464-3511 (48 tracks, Khemenu/ruin/"Past Repast" mood pieces; sub-area unsure); disc 3 = track:3512-3519 (battle/boss block: "Wrathful Streaming Gold", "Swirls of Shamshir", "Swirls of Sachmis", "Rhapsodia Roscida", "Quintempus Niteastetae", "Polumnia Omnia", "God-Devouring Mania"; which boss each belongs to is unsure).
Millelith's Watch (216): disc 1 = 2879-2891 (Chasm surface); disc 2 = 2852-2872 (underground, "Decayed in the Darkness" onward are long set pieces); disc 3 = 2873-2878 (battle: "Irresistible Force" ... "Inevitable Conflict").
Cantus Aeternus (501): disc 1 = 2225-2241 (Italian titles, Remuria/Amoene history); disc 2 = 2203-2220 (city + Requiem sequence "Tuba Mirum" ... "Lacrimosa"); disc 3 = 2221-2224 (finale / boss block, "Absolutio Absoluta Absolutissime").
Natlan "Eternal Sun, Eternal Want" (504): disc 1 = 2333-2359; disc 2 = 2307-2326 (grave/darkness/"Serpent's Endgame", "Formidable Usurper": looks like Abyss/Cenote story); disc 3 = 2327-2332 (battle-ish: "To the End of All Wars", "Shaping the Struggle").
Natlan "Radiance Aflame" (516): disc 1 = 2988-3017 (exploration, Tollan, Kukulkan), disc 2 = 2960-2982 (tribal / Mavuika story, "Here Cometh the Flamelord", "Blaze to Break the Dawn"), disc 3 = 2983-2987 (finale: "Vitas Corrodens Pestis", "Ode of Resurrection: Recapitulation", "The Chosen of Dragons' Trials"; boss block, unsure).
Nod-Krai (521): disc 1 = 5267-5304 (port / lakes / moon / Frostmoon-themed overworld), disc 2 = 5208-5251 (exploration + story: Lempoinen, Kuunsilta, "Roiling Streets"), disc 3 = 5252-5266 (battles/finale: "Syntyloitsut of Koitar", "The Iron-Cast Torrent", "What Sleeps in Shadow Now Wakes", "Duckle 'Em Down!").
Dragonspine (232): all 17 tracks (3587-3603).

Disc ordering trap: in 216, 501, 504, 516, 517, 521 the ref numbers of disc N+1 are *lower* than disc N (e.g. 517 disc 3 = 3512-3519 comes before disc 1 = 3520-3571). Anything ordering by track id will scramble discs.

## 2. Characters

The Stellar Moments titles are theme names, not character names, so every mapping below is my inference from the title (and, where noted, an article for Vol. 4). **None of these characters exists as an artist** (searched). "Existing artist" is therefore null throughout.

### 2a. High/medium confidence (safe to propose)

| Character | Nation | Element | Theme tracks | Conf. |
|---|---|---|---|---|
| Venti | Mondstadt | Anemo | track:3342 "Bard's Adventure" | M |
| Fischl | Mondstadt | Electro | track:3346 "Ouverture der ewigen Nacht", track:3347 "Sieh an, mein Sommernachtgarten!" | H |
| Mona | Mondstadt | Hydro | track:3349 "Surge of Prophecies" | M |
| Albedo | Mondstadt | Geo | track:3356 "Genius of Takwin" | M |
| Aloy | (Outlander) | Cryo | track:3374 "Good Hunting on a New Horizon" | H |
| Ganyu | Liyue | Cryo | track:3357 "Qilin's Prance" | H |
| Zhongli | Liyue | Geo | track:3358 "Rex Incognito" | M |
| Xiangling | Liyue | Pyro | track:3345 "Flaming Fry" | M |
| Xinyan | Liyue | Pyro | track:3353 "Rockin' With Fire" | M |
| Xiao | Liyue | Anemo | track:3359 "Path of Yaksha" | H |
| Hu Tao | Liyue | Pyro | track:3360 "Broker Betwixt Life and Death" (H), track:3361 "Any Last Words?" (M) | H |
| Yanfei | Liyue | Pyro | track:3363 "Marching of Xiezhi" | H |
| Tartaglia (Childe) | Snezhnaya | Hydro | track:3350 "Letter From Ajax", track:3351 "From Snezhnaya With Boldness" | H |
| Kaedehara Kazuha | Inazuma | Anemo | track:3367 "Drifter's Destiny", track:3368 "Flow of Autumn Wind" | M |
| Kamisato Ayaka | Inazuma | Cryo | track:3369 "Shirasagi Princess" | H |
| Sayu | Inazuma | Anemo | track:3370 "Muji-Muji Chaos!" | H |
| Raiden Shogun | Inazuma | Electro | track:3371 "Eternity in a Moment" | M |
| Yoimiya | Inazuma | Pyro | track:3372 "Blossoms of Summer Night" (M), track:3366 "Iridescent Summer Day" (L) | M |
| Kujou Sara | Inazuma | Electro | track:3373 "Will of Thunder" | M |
| Yae Miko | Inazuma | Electro | track:3387 "As Miko Pleases" | H |
| Dori | Sumeru | Electro | track:3398 "Thanks for Your Patronage!" | H |
| Wanderer | Sumeru | Anemo | track:3406 "Novatio Novena" (named in a Sportskeeda article on the Vol. 4 tracklist) | H |
| Faruzan | Sumeru | Anemo | track:3408 "Whirling of Vairambhaka" (same source) | H |
| Dehya | Sumeru | Pyro | track:3410 "Immaculate Ardency" (same source) | H |
| Chevreuse | Fontaine | Pyro | track:3434 "Voici la grenadiere !" | M |
| Mualani | Natlan | Hydro | track:3450 "Ho'olauna aloha!" (Hawaiian) | M |
| Mavuika | Natlan | Pyro | track:2198-2202 (album:500, character trailer song; 4 language versions + instrumental) | H |
| Skirk | (unsure; Snezhnaya/Abyss link) | Cryo | track:5305-5306 (album:453, character trailer song) | H |

### 2b. Unresolved theme tracks (I will not guess a single name)

Stellar Moments tracks whose character I could not pin down, with my best guess(es) where I have one (all L):
Vol. 1: 3343 "Let's Go, Crimson Knight!" (Diluc / Amber?), 3344 "Where the Sunlight Flees", 3348 "Preserver of Fortune", 3352 "Exclusive Specialty", 3354 "Nimble as Lightning" (Keqing?), 3355 "Contemplation in Snow".
Vol. 2: 3362 "Shadow of Nemesis", 3364 "The Frozen Emblem" (Eula?), 3365 "Dance of Aphros", 3375 "Tactician's Grit" (Gorou/Kokomi?), 3376-3379 (Kokomi/Thoma/Itto/Raiden second theme?).
Vol. 3 (3380-3405): all except Dori and Yae Miko (candidates: Shinobu, Heizou, Yelan, Ayato, Kirara, Layla, Nilou, Cyno, Candace, Tighnari, Collei, Nahida).
Vol. 4: 3407, 3409, 3411-3433 except the three named above (candidates: Alhaitham, Baizhu, Charlotte, Mika, Yaoyao, Lyney, Lynette, Freminet, Neuvillette ("Parousia Diluvi" 3426?), Furina, Wriothesley, Navia, Kaveh).
Vol. 5 (3432-3463): everything except 3434 and 3450 (Italian/French/Hawaiian/Spanish titles hint Clorinde, Navia, Chiori, Sethos, Kinich ("Maverick Hunter" 3453?), Citlali, Xilonen, Kachina, Mavuika/Skirk-related "Infinite Cosmodynamics" / "Interstellar Drift").
Vol. 6 (5369-5398; 2026, beyond my knowledge): all unresolved. Titles hint at Nod-Krai and Natlan casts (e.g. Finnish "Lumipyhaemetsaen Polkka" 5387, Greek "Anekdota en Nykti" 5388, "Goodbye, or Another Tomorrow of Chue'q Chik" 5383, "Machination of Mehenet" 5391). Vol. 6 tracks credit a per-track composer artist, which can help identify them later.
Also each Stellar Moments album mixes character themes with non-character tracks (event/teaser tracks per the Vol. 4 article), so not every track is a character.

Vol. 1 (225) is credited to Yu-Peng Chen; tracks 3344, 3347, 3349, 3351, 3352, 3353 additionally credit Dimeng Yuan (artist:279).

## 3. Bosses / Archons

Boss tracks are mostly in the Shimmering Voyage albums (221-224, 455), which I did not read; bosses cannot be named without reading them. What the read albums show:

| Boss / group | Nation | Tracks | Conf. |
|---|---|---|---|
| Stormterror / Dvalin | Mondstadt | track:3575 "A Storm, A Spire, and A Sanctum (Dvalin's Nest)", track:3576 "Caelestinum Finale Termini" (M), track:3582 "A Tale of Two Dragons" (M); album:231 | M |
| Sumeru Desert battle block | Sumeru | track:3512-3519 (album:517 disc 3) | bosses unsure |
| Chasm battle block | Liyue | track:2873-2878 (album:216 disc 3) | unsure |
| Remuria finale | Fontaine | track:2221-2224 (album:501 disc 3) | unsure |
| Natlan finale (Radiance Aflame) | Natlan | track:2983-2987 | unsure |
| Natlan battle block (Eternal Sun, Eternal Want) | Natlan | track:2327-2332 | unsure |
| Nod-Krai finale block | Nod-Krai | track:5252-5266 | unsure |
| Dragonspine finale | Mondstadt | track:3601 "Finale of the Snowtomb" (L) | L |
| Archon / Mavuika character trailer | Natlan | album:500 | H |

Recommended next step for bosses: read albums 221-224 and 455 (about 320 tracks) in a separate pass; their titles are likely boss/mob names.

## 4. Artist existence checks

Searched (kinds artist): Venti, Fischl, Tartaglia, Ganyu, Zhongli, Albedo, Xiangling, Xinyan, Xiao, Hu Tao, Kazuha, Ayaka, Raiden, Mona, Yanfei, Sayu, Yoimiya, Kujou Sara, Yae Miko, Dori, Faruzan, Dehya, Aloy, Chevreuse, Mualani, Mavuika, Skirk, Wanderer, Neuvillette. **No matches** for any of them. Near-misses were unrelated people ("Ayaka" -> Eri Kitamura/Sayaka Miki, "Sayu" -> Sayuri, "Dori" -> Midori Tsukimiya), none a match. Existing artists to be aware of: Peijia You (artist:452), Aimer (artist:278), Tia Ray (artist:273), Chrissy Costanza (artist:274), MIYEON (artist:275), Cecilia Cara (artist:277), AURORA (artist:454), Dimeng Yuan (artist:279).

## 5. Oddities (list only)

1. **Franchise gap**: 211 tracks (albums 456, 457, 200, 521, 453, 455, 520) are not in copyright:15; 520 is in a separate copyright:9 "Footprints of the Traveller" (spelling differs from the album titles "Traveler"; copyright:9 has only 9 tracks, while Footprints Vol. 1-3 sit in copyright:15).
2. **Duplicate composer artists, English vs Chinese spelling** (each is one person across albums): Peijia You artist:452 / "Peijia You HOYO-MiX" artist:456 / 尤裴佳 artist:463; LUNAN artist:451 / 路南 artist:458; Yang Lee artist:444 / 李洋 artist:464; Yijun Jiang artist:445 / 姜以君 artist:462; Linyao Feng artist:447 / 冯琳尧 artist:461; Xin Zhao artist:448 / 赵鑫 artist:460; Yuxi Wang artist:443 / 王予曦 artist:466; Arcangelo Chen artist:449 / 陈子敏 artist:459; Caroline Luo artist:453 / 罗静怡 artist:465; Deer Suo artist:446 / 索德尔 artist:467 (the pairings are my identification, unsure for 446/467 and 449/459). artist:456 "Peijia You HOYO-MiX" is a mis-parse of the credit "Peijia You (HOYO-MiX)" (creditedAs preserves it). Ziyu Che artist:450 has no Chinese twin seen.
3. **Inconsistent titles**: "Vol. 2" without comma vs ", Vol. 3"; "Shimmering Voyage Vol. 5" vs ", Vol. 4"; Stellar Moments Vol. 1 has no volume number; Vol. 5 carries a subtitle "(Character Theme Original Soundtrack)" that the other volumes lost (their formerName keeps "(Original Game Soundtrack)" variants); Footprints "Vol. 2/3" vs ", Vol. 4".
4. **Name kinds**: album:500's "Genshin Impact - ..." names are `alias`, every other album uses `formerName`. album:200 has no Genshin name at all and a Chinese-prefixed title; album:456, 457 formerName entries exist but the tracks have no franchise.
5. **Credits**: album:200 tracks have no composer credit and no disc number. Blazing Heart (Japanese Version) (track:2200) has no vocalist credit though the other versions do. The "Peijia You HOYO-MiX" composer sits on the anniversary single.
6. **Album artist split**: 7 albums (2020-2021) are album-artist Yu-Peng Chen; later ones HOYO-MiX. Yu-Peng Chen's 7 releases are co-credited with HOYO-MiX per track.
7. **Release years vs versions**: Vol. 6 (2026) and When Lanterns Echo the Moon (2026) postdate my knowledge; their version and sub-area are guesses.
8. **Disc ordering**: disc 2/3 track refs sort before disc 1 in several albums (see section 1).
9. Shimmering Voyage Vol. 5 and Radiance Aflame etc. show `playCount` > 0 on some albums only because of earlier listening; irrelevant to the structure.
10. No duplicate albums found. No Genshin album is missing from the HOYO-MiX/Yu-Peng Chen artist pages; other artists' Genshin albums (arrangements, covers) were not searched beyond `find "Genshin"` (39 album hits) so cover/arrangement albums by other artists may exist.

## 6. Apply-ready JSON

`type` values: region, battle, char, story, song, launch, event. `franchiseGap` true means the album's tracks are not in copyright:15 today. Versions are approximate. `existingArtist` is null everywhere (verified, section 4).

```json
{
  "albums": [
    {"ref":"album:231","type":"launch","nation":"Mondstadt","subArea":null,"version":"1.0","franchiseGap":false},
    {"ref":"album:502","type":"region","nation":"Mondstadt","subArea":null,"version":"1.0","franchiseGap":false},
    {"ref":"album:511","type":"region","nation":"Liyue","subArea":null,"version":"1.0","franchiseGap":false},
    {"ref":"album:232","type":"region","nation":"Mondstadt","subArea":"Dragonspine","version":"1.2","franchiseGap":false},
    {"ref":"album:219","type":"region","nation":"Inazuma","subArea":null,"version":"2.0","franchiseGap":false},
    {"ref":"album:510","type":"region","nation":"Inazuma","subArea":"Enkanomiya (unsure)","version":"2.4","franchiseGap":false},
    {"ref":"album:216","type":"region","nation":"Liyue","subArea":"The Chasm","version":"2.6","franchiseGap":false},
    {"ref":"album:508","type":"region","nation":"Sumeru","subArea":"Rainforest","version":"3.0","franchiseGap":false},
    {"ref":"album:517","type":"region","nation":"Sumeru","subArea":"Desert","version":"3.1","franchiseGap":false},
    {"ref":"album:509","type":"region","nation":"Fontaine","subArea":null,"version":"4.0","franchiseGap":false},
    {"ref":"album:515","type":"region","nation":"Fontaine","subArea":null,"version":"4.x","franchiseGap":false},
    {"ref":"album:501","type":"region","nation":"Fontaine","subArea":"Remuria","version":"4.x","franchiseGap":false},
    {"ref":"album:512","type":"region","nation":"Liyue","subArea":"Chenyu Vale (unsure)","version":"4.4","franchiseGap":false},
    {"ref":"album:514","type":"region","nation":"Natlan","subArea":null,"version":"5.0","franchiseGap":false},
    {"ref":"album:504","type":"region","nation":"Natlan","subArea":null,"version":"5.0","franchiseGap":false},
    {"ref":"album:516","type":"region","nation":"Natlan","subArea":null,"version":"5.x","franchiseGap":false},
    {"ref":"album:521","type":"region","nation":"Nod-Krai","subArea":null,"version":"6.0","franchiseGap":true},
    {"ref":"album:221","type":"battle","nation":null,"subArea":null,"version":"1.x-2.0","franchiseGap":false},
    {"ref":"album:222","type":"battle","nation":null,"subArea":null,"version":"2.x","franchiseGap":false},
    {"ref":"album:223","type":"battle","nation":null,"subArea":null,"version":"3.x","franchiseGap":false},
    {"ref":"album:224","type":"battle","nation":null,"subArea":null,"version":"4.x","franchiseGap":false},
    {"ref":"album:455","type":"battle","nation":null,"subArea":null,"version":"5.x","franchiseGap":true},
    {"ref":"album:225","type":"char","nation":null,"subArea":null,"version":"1.x-2.x","franchiseGap":false},
    {"ref":"album:226","type":"char","nation":null,"subArea":null,"version":"2.x","franchiseGap":false},
    {"ref":"album:227","type":"char","nation":null,"subArea":null,"version":"3.x","franchiseGap":false},
    {"ref":"album:228","type":"char","nation":null,"subArea":null,"version":"4.x","franchiseGap":false},
    {"ref":"album:229","type":"char","nation":null,"subArea":null,"version":"4.x-5.x","franchiseGap":false},
    {"ref":"album:456","type":"char","nation":null,"subArea":null,"version":"5.x-6.x","franchiseGap":true},
    {"ref":"album:505","type":"story","nation":null,"subArea":null,"version":"1.x-2.x","franchiseGap":false},
    {"ref":"album:506","type":"story","nation":"Sumeru","subArea":null,"version":"3.x","franchiseGap":false},
    {"ref":"album:507","type":"story","nation":"Fontaine","subArea":null,"version":"4.x","franchiseGap":false},
    {"ref":"album:520","type":"story","nation":"Natlan","subArea":null,"version":"5.x","franchiseGap":true,"note":"tracks are in copyright:9, not copyright:15"},
    {"ref":"album:500","type":"song","nation":"Natlan","subArea":null,"version":"5.x","franchiseGap":false,"character":"Mavuika"},
    {"ref":"album:453","type":"song","nation":null,"subArea":null,"version":"5.x","franchiseGap":true,"character":"Skirk"},
    {"ref":"album:454","type":"song","nation":null,"subArea":null,"version":"5.x","franchiseGap":false},
    {"ref":"album:530","type":"song","nation":"Natlan","subArea":null,"version":"5.0","franchiseGap":false},
    {"ref":"album:220","type":"song","nation":null,"subArea":null,"version":"4.x","franchiseGap":false},
    {"ref":"album:513","type":"song","nation":"Fontaine","subArea":null,"version":"4.0","franchiseGap":false},
    {"ref":"album:200","type":"event","nation":"Liyue","subArea":null,"version":"5.x","franchiseGap":true},
    {"ref":"album:457","type":"event","nation":null,"subArea":null,"version":"6.x","franchiseGap":true}
  ],
  "characters": [
    {"name":"Venti","nation":"Mondstadt","element":"Anemo","themeTracks":["track:3342"],"confidence":"M","existingArtist":null},
    {"name":"Fischl","nation":"Mondstadt","element":"Electro","themeTracks":["track:3346","track:3347"],"confidence":"H","existingArtist":null},
    {"name":"Mona","nation":"Mondstadt","element":"Hydro","themeTracks":["track:3349"],"confidence":"M","existingArtist":null},
    {"name":"Albedo","nation":"Mondstadt","element":"Geo","themeTracks":["track:3356"],"confidence":"M","existingArtist":null},
    {"name":"Aloy","nation":null,"element":"Cryo","themeTracks":["track:3374"],"confidence":"H","existingArtist":null},
    {"name":"Ganyu","nation":"Liyue","element":"Cryo","themeTracks":["track:3357"],"confidence":"H","existingArtist":null},
    {"name":"Zhongli","nation":"Liyue","element":"Geo","themeTracks":["track:3358"],"confidence":"M","existingArtist":null},
    {"name":"Xiangling","nation":"Liyue","element":"Pyro","themeTracks":["track:3345"],"confidence":"M","existingArtist":null},
    {"name":"Xinyan","nation":"Liyue","element":"Pyro","themeTracks":["track:3353"],"confidence":"M","existingArtist":null},
    {"name":"Xiao","nation":"Liyue","element":"Anemo","themeTracks":["track:3359"],"confidence":"H","existingArtist":null},
    {"name":"Hu Tao","nation":"Liyue","element":"Pyro","themeTracks":["track:3360","track:3361"],"confidence":"H","existingArtist":null},
    {"name":"Yanfei","nation":"Liyue","element":"Pyro","themeTracks":["track:3363"],"confidence":"H","existingArtist":null},
    {"name":"Tartaglia","nation":"Snezhnaya","element":"Hydro","themeTracks":["track:3350","track:3351"],"confidence":"H","existingArtist":null},
    {"name":"Kaedehara Kazuha","nation":"Inazuma","element":"Anemo","themeTracks":["track:3367","track:3368"],"confidence":"M","existingArtist":null},
    {"name":"Kamisato Ayaka","nation":"Inazuma","element":"Cryo","themeTracks":["track:3369"],"confidence":"H","existingArtist":null},
    {"name":"Sayu","nation":"Inazuma","element":"Anemo","themeTracks":["track:3370"],"confidence":"H","existingArtist":null},
    {"name":"Raiden Shogun","nation":"Inazuma","element":"Electro","themeTracks":["track:3371"],"confidence":"M","existingArtist":null},
    {"name":"Yoimiya","nation":"Inazuma","element":"Pyro","themeTracks":["track:3372"],"confidence":"M","existingArtist":null},
    {"name":"Kujou Sara","nation":"Inazuma","element":"Electro","themeTracks":["track:3373"],"confidence":"M","existingArtist":null},
    {"name":"Yae Miko","nation":"Inazuma","element":"Electro","themeTracks":["track:3387"],"confidence":"H","existingArtist":null},
    {"name":"Dori","nation":"Sumeru","element":"Electro","themeTracks":["track:3398"],"confidence":"H","existingArtist":null},
    {"name":"Wanderer","nation":"Sumeru","element":"Anemo","themeTracks":["track:3406"],"confidence":"H","existingArtist":null},
    {"name":"Faruzan","nation":"Sumeru","element":"Anemo","themeTracks":["track:3408"],"confidence":"H","existingArtist":null},
    {"name":"Dehya","nation":"Sumeru","element":"Pyro","themeTracks":["track:3410"],"confidence":"H","existingArtist":null},
    {"name":"Chevreuse","nation":"Fontaine","element":"Pyro","themeTracks":["track:3434"],"confidence":"M","existingArtist":null},
    {"name":"Mualani","nation":"Natlan","element":"Hydro","themeTracks":["track:3450"],"confidence":"M","existingArtist":null},
    {"name":"Mavuika","nation":"Natlan","element":"Pyro","themeTracks":["track:2198","track:2199","track:2200","track:2201","track:2202"],"confidence":"H","existingArtist":null},
    {"name":"Skirk","nation":null,"element":"Cryo","themeTracks":["track:5305","track:5306"],"confidence":"H","existingArtist":null}
  ],
  "bosses": [
    {"name":"Stormterror (Dvalin)","nation":"Mondstadt","tracks":["track:3575","track:3576","track:3582"],"confidence":"M"},
    {"name":"Sumeru desert battle block","nation":"Sumeru","tracks":["track:3512","track:3513","track:3514","track:3515","track:3516","track:3517","track:3518","track:3519"],"confidence":"L"},
    {"name":"Chasm battle block","nation":"Liyue","tracks":["track:2873","track:2874","track:2875","track:2876","track:2877","track:2878"],"confidence":"L"},
    {"name":"Remuria finale block","nation":"Fontaine","tracks":["track:2221","track:2222","track:2223","track:2224"],"confidence":"L"},
    {"name":"Radiance Aflame finale block","nation":"Natlan","tracks":["track:2983","track:2984","track:2985","track:2986","track:2987"],"confidence":"L"},
    {"name":"Eternal Sun battle block","nation":"Natlan","tracks":["track:2327","track:2328","track:2329","track:2330","track:2331","track:2332"],"confidence":"L"},
    {"name":"Nod-Krai finale block","nation":"Nod-Krai","tracks":["track:5252","track:5253","track:5254","track:5255","track:5256","track:5257","track:5258","track:5259","track:5260","track:5261","track:5262","track:5263","track:5264","track:5265","track:5266"],"confidence":"L"}
  ]
}
```
