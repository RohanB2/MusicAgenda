# 🎵 Music Agenda

A Mac and iPhone app for the albums you mean to listen to. Search Apple's catalog, build an agenda, and check off songs as you go.

## Screenshots

| Home | Search |
|---|---|
| ![Home on Mac](Screenshots/Mac_Home.png) | ![Search on Mac](Screenshots/Mac_Search.png) |
| **Album** | **Artist** |
| ![Album on Mac](Screenshots/Mac_Album.png) | ![Artist on Mac](Screenshots/Mac_Artist.png) |

| Home | Search | Album | Widget |
|---|---|---|---|
| ![Home on iPhone](Screenshots/iPhone_Home.png) | ![Search on iPhone](Screenshots/iPhone_Search.png) | ![Album on iPhone](Screenshots/iPhone_Album.png) | ![Widget on iPhone](Screenshots/iPhone_Widget.png) |

## Features

- **Search as you type** across albums, artists and songs. Mix artist and title in any order ("tyler the creator igor"); small typos are fine. Editions of the same album are grouped.
- **Browse** Apple's most-played albums, overall or by genre.
- **Agenda → In Progress → Completed.** Albums move along as you check off songs. Drag to reorder the agenda.
- **Likes, track notes, star ratings and album reviews.**
- **Dashboard** with what to continue, listening per week, ratings and top artist.
- **Widgets** in three sizes. Check off songs without opening the app.
- **Sync over Wi-Fi** between Mac and iPhone, with no account or server.
- **Backup and restore** to a file, in Settings.

## Install

Needs Xcode 26 and a free Apple ID added under Xcode → Settings → Accounts. Runs on macOS 26.3 and iOS 18 or later.

**Mac:** choose the `MusicAgenda` scheme and *My Mac*, build, then copy `Music Agenda.app` from the Release build folder to Applications.

**iPhone:** full steps are in [INSTALL_IPHONE.md](INSTALL_IPHONE.md). In short: connect the phone, turn on Settings → Privacy & Security → Developer Mode, choose the phone in Xcode and run. The first time, trust the certificate in Settings → General → VPN & Device Management.

With a free Apple ID, **the iPhone app stops opening after 7 days**. Run it from Xcode again to renew it. Don't delete the app first: that deletes its library.

## Sync

1. On the Mac, open Settings and choose **Sync with iPhone**. It shows a code.
2. On the iPhone, open Home → Settings and type the code.
3. Allow local network access on both when asked.

Both apps must be open and near each other. Changes are saved on each device first and merged field by field, so a song checked off on the phone and a note written on the Mac both survive. If both changed the same thing, the newer change wins. The connection is encrypted with a key made from the code.

## Project layout

| Folder | What's in it |
|---|---|
| `Shared/` | Models, database location, merging and artwork cache, used by the app and widget |
| `MusicAgenda/App` | App entry point and Mac and iPhone navigation |
| `MusicAgenda/Catalog` | Apple catalog requests, charts, and search ranking |
| `MusicAgenda/Library` | Every change to the library, plus backup |
| `MusicAgenda/Sync` | Pairing, discovery and the encrypted connection |
| `MusicAgenda/Views` | Screens |
| `MusicAgendaWidget/` | Widgets |
| `MusicAgendaTests/`, `MusicAgendaUITests/` | Unit tests, and a full run through the iPhone app |

Built with SwiftUI, SwiftData, WidgetKit, Swift Charts and the Network framework. No third-party packages.

To try changes without touching your library, launch with `-library SomeName`.

## License

This project is for personal use.
