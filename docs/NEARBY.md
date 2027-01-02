# Nearby devices

Two devices on the same Wi-Fi compare their libraries and copy songs to each
other, with everything known about them. Phone and PC, two phones or two PCs: the
code is the same on both sides. No server, account or cloud in between.

What travels is the bundle of [TRANSFER.md](TRANSFER.md), merged by the same
importer, so the same promises hold: blanks are filled, nothing is overwritten,
and syncing never deletes anything on the other side.

## The parts

| File | What it does |
|---|---|
| `services/nearby/nearby_discovery.dart` | finds devices that have the page open |
| `services/nearby/nearby_links.dart` | ways there without a shared Wi-Fi |
| `android/.../NearbyLinks.kt` | those ways on Android |
| `windows/runner/bluetooth_link.cpp` | Bluetooth on Windows |
| `services/nearby/pairing.dart` | the six digits |
| `services/nearby/nearby_server.dart` | answers the other device |
| `services/nearby/nearby_client.dart` | asks the other device |
| `services/nearby/nearby_service.dart` | ties them to the app, `nearbyProvider` |
| `data/nearby/library_comparison.dart` | what each has that the other lacks |
| `data/nearby/bundle_subset.dart` | the part of a bundle about some songs |
| `data/nearby/incoming_songs.dart` | songs on their way into the library |
| `data/nearby/shared_catalog.dart` | artists and albums two people both have |
| `data/nearby/song_remover.dart` | songs taken off a phone |
| `data/nearby/song_editor.dart` | one song corrected, or deleted for good |
| `features/nearby/` | the page, for a phone and for a wide window |

A device starts to listen when the page is opened, and goes on after the page is
closed for as long as it is connected to another one.

## Finding each other

Each device calls out by UDP broadcast every three seconds on port 47831 and
answers any call it hears, to the caller alone. Many phones never see broadcasts
but do see the answer to their own, so one side hearing the other is enough.

Some networks block this, guest Wi-Fi above all, and so can a firewall. Hence
"Enter an address". Either device can start and copy both ways, so where a PC's
firewall refuses the phone, starting from the PC works.

## Without a shared Wi-Fi

**A network of the phone's own.** "Connect directly" has Android make a network
just for this (`startLocalOnlyHotspot`), with a name and password it picks. A
phone joins by pointing its camera at the QR code, a computer by picking the
network and typing the password. From there on it is the same as on any Wi-Fi.
The network has no internet and ends with the page. Android 13 and later ask to
allow nearby devices for it, earlier versions to allow the location, which has to
be on.

The phone that joins would go on using mobile data, since the network has no
internet. While the page is open, `followWifi` ties the app to the Wi-Fi.

**Bluetooth.** For any two devices that were paired in their Bluetooth settings.
The app finds no new ones itself, so it does not need the permission to scan. It
uses a serial connection (RFCOMM) under a service id of its own, at roughly
0.2 MB a second, most of a minute for a song.

Only the way there differs. The native code opens a port on the device itself,
and passes on everything between that port and Bluetooth. The client connects to
it as to any address, and over there it comes out at the server. So the
certificate, the pairing code and taking up a cut transfer are the same, and the
native code only sees encrypted bytes. There is room for one such connection
between two devices, which is why the client then uses a single one and waits
longer (`isSlow`). The port is made anew each time and never stored as an
address.

A device can be called over Bluetooth while its page is open. On Android 12 and
later that is so once the person tapped "Use Bluetooth" there and allowed it.

## Pairing and encryption

Every device makes itself a certificate once. The connection is TLS, and a
paired device is recognised by its certificate's fingerprint, not by its name or
address.

The first time, both screens show the same six digits, worked out from both
certificates and a random number from each. Somebody in between would have to
present a certificate of their own, which changes the digits. The device that is
asked commits to its number before seeing the other, so nobody can try numbers
until the digits fit. Both people have to say yes.

Pairing also asks whose device it is. Hearts, ratings, notes, play counts and
playlists only travel between devices of the same person.

## Same song or not

By the fingerprint of the audio (`content_key`, then `quick_key`), so different
tags do not matter. File name and size only count for a file that has no
fingerprint yet: two different songs called `01.mp3` can have the same size. Last
comes title, artist and a length within two seconds, which catches the same song
in another format.

Tags and the picture inside a file are not part of the fingerprint. So "Update
the details on both" gives an album its cover from the device that has one, and
the file itself stays as it is. An album is found by its name, or else by having
exactly the same songs, two at least.

## A song on its way

Songs are put together in the app's own storage, a part at a time. A connection
that drops is taken up again where it stopped. A complete song is checked, moved
into the music folder and added to the library, fifty at a time, so whatever had
arrived when things broke off is kept. A file that is already there under that
name is never replaced.

New songs go into `transfer_from_<device>` inside the music folder, with the
folders they had over there. A switch on the page puts them straight into the
music folder instead. A song that was taken off this device, or whose file was
lost, goes back to where it was.

Names from the other device are not trusted: `safe_path.dart` takes out
everything that could lead outside the music folder.

## Side by side

A computer with a window at least 1000 wide shows both libraries next to each
other (`nearby_side_by_side.dart`): this device on the left, the other on the
right, the songs on both on the same line. Arrows between them say what goes
where, for a song, an album or everything shown. Nothing moves until "Sync".

"Differences" (`nearby_settle.dart`) lists the songs, albums and artists on both
where the two sides are not the same: title, artists, album, track number, year,
cover, lyrics, notes, kind, description, other names, links, tags, franchise.
Picking a side changes the other one with the next sync, and what is left open
stays as it is on each. What only one side says replaces nothing, so it is picked
from the start, except over Bluetooth, where the pictures would take too long. An
album that only one side knows the artist of is still the same album, unless
another one there has its name. Between somebody's own devices only; with someone
else's, "In common" is there instead.

A side that was picked goes as a bundle with only those facts, and `settles` says
that it replaces what is there. A device refuses that from someone else's. It
says in its introduction whether it can do it: 0.6.0-beta.4 and earlier cannot,
and then only this device can be changed.

A click on a song, an album or an arrow picks it. With Shift, everything from
the last one clicked up to there is picked or let go in the same way: an arrow
only its own way, a row whichever way it can go. Albums that are closed count
with all their songs. Ctrl picks an album without opening it.

**Listening** (`song_preview.dart`). Each song has a play button, on either side.
It is played on this device, by an engine of its own, so the queue stays as it
is; the player pauses and goes on afterwards. A song of the other device is first
brought whole into a temporary folder, unless the same file is here. Over Wi-Fi
that takes a moment, over Bluetooth most of a minute. The folder goes with the
page.

**Editing** (`song_edit_dialog.dart`). Title, artists, album, track, disc and year
of a song on either side, at once and not with the next "Sync". One that is on
both is changed on both, unless that is unticked. Only the fields that were
changed are sent, with artists and albums by name.

**Deleting** is in that dialog, after a second question. Unlike "Making room", the
file and the song's row both go, on that one device. The song is checked to be
still the one that was shown, and it stays in the library when its file could not
be deleted, for example because somebody said no to Android's question.

Both are for somebody's own devices, and the one that is asked refuses anyone
else. It says in its introduction that it can (`edits`): 0.6.0-beta.5 and earlier
cannot, and then only songs here can be changed.

## With the page closed

A click beside the page, its X or Android's back button closes it. The
connection, what was picked and a transfer under way all go on: they belong to
`NearbyWork` (`nearby_work.dart`) and not to the page. The arrow at the top of
the page ends the connection instead.

`NearbyBanner` sits above the player wherever somebody is in the app. It says
which device this one is connected to, how far a transfer is and how it went,
and has "Open" and "Stop" ("Disconnect" when nothing is under way).

The device that was connected to shows the same. Every request carries a number
for the connection (`x-marmelade-visit`), and `POST /here`, which takes the
place of `hello`, says what is going on. Without a word for ten seconds, a
minute over Bluetooth, its banner says "Reconnecting". After ten minutes it gives
up.

Either side can stop, and the other one then says who it was: "stopped the
transfer" or "ended the connection". The one that connected says so with
`POST /bye`. The other one cannot call it, so it answers the next request of that
connection with `stopped`, and goes on listening for a moment to be able to.
Songs that were complete by then are kept. "Stop" ends a transfer, and only
"Disconnect" the connection, except on the device that was connected to, which
can only end both.

`follows` in the introduction says that a device knows all this. 0.6.0-beta.6
and earlier do not: a transfer to them works as before, but their banner does not
exist, and they are not told who stopped.

All of this is while the app itself runs. Android may suspend an app that is in
the background, and then the other device shows "Reconnecting".

## When the other device goes quiet

While two devices are connected, `NearbyWork` asks the other device every four
seconds whether it is there, every fifteen over Bluetooth and then only while
nothing else uses the connection. After two misses in a row "Reconnecting…"
shows in the bar at the top. The page and everything picked stay, and what needs
the other device waits. It is asked every two seconds from then on, where it was
and where it has been heard since. Once it answers, the libraries are compared
again, since it may have other songs by then and has forgotten what it had shown.

A transfer waits about a minute for the connection. Gone for longer, it ends, and
starts again by itself once the device is back. Songs that arrived are no longer
picked by then, and a song that was cut goes on in its middle. Closing the message
about it calls that off.

## Making room

On a phone, "On both" also takes songs off the device, by album, artist or
franchise. `data/nearby/song_remover.dart` deletes the files and gives their rows
the status `away`. The songs stay in the library with everything about them,
marked "Not on this device", and playback passes over them. "Only there" brings
them back as the songs they were.

`away` is not `missing`. It is no warning, "Delete all" leaves it alone, and a
scan keeps it unless the file is there again.

Nothing goes that would be lost by it:

- Only songs that a paired device of the same person has, and never when its
  file is lesser: an MP3 there does not cover a FLAC here.
- That device is asked again right before, and looks at the files themselves.
- Nothing is deleted on the other device.

From Android 11 on, files that something else put on the phone, such as a
computer over a cable, are only deleted after a question of the system. What is
refused there stays a song of this device.

## Someone else's device

Songs are exchanged as between devices of the same person, without anything
personal. In place of "On both" there is "In common": the artists and albums both
have, whether or not they share a song, where the other library says more or
something else. That is the picture or cover, year, kind, description, other
names and links.

What is empty here is ticked from the start, what would replace something is
not. Each part can be picked by itself. Only the device it is picked on changes,
and only in what was picked: hearts, ratings, history, tags, playlists and what
is hidden stay as they are.

Artists are matched by name, then by another name of either side. Albums are
matched by name and artist. When two here have the same name, neither is shown,
since it is not known which one is meant.

## Franchises

They travel with their name, picture, other titles and what belongs to them.
Chapters, maps and versions stay behind.

## Tests

`test/support/nearby_machine.dart` is a whole device with a library of its own.
The tests in `test/services/nearby/` and `test/ui/nearby_dialog_test.dart` have
two of them talk over the real network stack of the computer. Bluetooth is played
by `test/support/fake_links.dart`, one slow connection at a time; the native code
itself can only be tried on real devices.
