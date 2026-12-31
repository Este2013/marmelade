# Nearby devices

Two devices on the same Wi-Fi compare their libraries and copy songs to each
other, with everything known about them. Phone and PC, two phones or two PCs: the
code is the same on both sides. No server, account or cloud in between.

What travels is the bundle of [TRANSFER.md](TRANSFER.md), merged by the same
importer, so the same promises hold: blanks are filled, nothing is overwritten,
and nothing is ever deleted on the other side.

## The parts

| File | What it does |
|---|---|
| `services/nearby/nearby_discovery.dart` | finds devices that have the page open |
| `services/nearby/pairing.dart` | the six digits |
| `services/nearby/nearby_server.dart` | answers the other device |
| `services/nearby/nearby_client.dart` | asks the other device |
| `services/nearby/nearby_service.dart` | ties them to the app, `nearbyProvider` |
| `data/nearby/library_comparison.dart` | what each has that the other lacks |
| `data/nearby/bundle_subset.dart` | the part of a bundle about some songs |
| `data/nearby/incoming_songs.dart` | songs on their way into the library |
| `data/nearby/shared_catalog.dart` | artists and albums two people both have |
| `data/nearby/song_remover.dart` | songs taken off a phone |
| `features/nearby/` | the page |

A device only listens while the page is open. A transfer that is running when
the page closes is finished first.

## Finding each other

Each device calls out by UDP broadcast every three seconds on port 47831 and
answers any call it hears, to the caller alone. Many phones never see broadcasts
but do see the answer to their own, so one side hearing the other is enough.

Some networks block this, guest Wi-Fi above all, and so can a firewall. Hence
"Enter an address". Either device can start and copy both ways, so where a PC's
firewall refuses the phone, starting from the PC works.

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

Names from the other device are not trusted: `safe_path.dart` takes out
everything that could lead outside the music folder.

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
- Nothing is deleted on the other device, and it is not told to.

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
two of them talk over the real network stack of the computer.
