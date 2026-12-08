# Copista

Copista digitises books with an overhead scanner on the Mac. You turn the page; Copista takes the picture by
itself when the page is still, splits the two pages at the spine, flattens the curve near the spine, and keeps
the untouched photograph next to the pages it made. Old books never have to be pressed flat.

It was made for the Biblioteca Hortícola, a digital library of old Portuguese gardening books.

**Status: early, and iterating.** Copista has been public since version 0.2.1: it is in use on real books, but
expect rough edges and changes from one version to the next.

**New in 0.2.4.** A cover or a loose sheet lying at an angle, up to about 45°, is now outlined and straightened
along its own edges, also when a desk lamp lights the mat around it: before, a cover turned by more than a few
degrees got a crooked outline, or none, and could be taken for an open book. And an open book held flat by glass
weights standing on its page edges keeps its top and bottom: the book's own rows above or below the weights were
taken for a ruler, and the page numbers and first lines were cut off.

*Leia em português: [LEIA-ME.md](LEIA-ME.md).*

## What it does

- **Live view** from the scanner, at the largest size it offers. Copista works with any standard UVC (USB Video
  Class) document camera: it starts the first USB camera that is not Apple's by itself (never an iPhone or a
  virtual camera), and any other camera the Mac sees can be chosen in the camera menu.
- **Automatic capture** (or manual, with Space): after the page has been turned and has stayed still for a
  moment, one picture is taken; a hand passing over the same spread does not take it again. With the book lifted
  away, it waits for the next one and photographs neither the empty mat nor the glass weights.
- **Open books**: the paper is found against the dark mat, the pages are split at the fold, and each page is
  flattened with [UVDoc](https://github.com/tanguymagne/UVDoc), a small neural network running on Core ML
  (about 0.2 s per page on an M4 Pro). The network sees the page alone (whatever lies past the fold, and the
  leaves fanned out beyond the page, are painted as mat), and a page with a ruled table is then squared by its
  rules. The flat page keeps the scale of the photograph.
- **Single sheets and covers** are straightened (perspective) from their outline, found with Apple Vision. In a
  book photographed open, the first and the last picture of a single page are taken as its covers, unless marked
  otherwise.
- **Skipped pages**: the printed page numbers are read as you go, and a warning sounds when a page seems to be
  missing.
- **Even light**: the scanner's light is measured once on white paper, and every page comes out evenly lit.
- **Nothing is lost**: the untouched photograph is always kept; retaking, reprocessing or removing a capture
  moves the old files to a `replaced` folder, never to the bin.
- **Scale**: measured once from an A4 sheet; written into every page, so PDFs come out at the real size.
- **Export** as PDF (JPEG pages embedded without recompression) or as a folder of numbered pages.
- English and European Portuguese, with a Help book in both.

## Requirements

- macOS 14 Sonoma or later; a Mac with Apple silicon is recommended for the flattening.
- An overhead scanner (document camera) that the Mac sees as a camera: any standard UVC document camera. Without
  one, a simulated scanner plays a folder of photographs, and any camera works for flat sheets.
- To build: Xcode 16 or later. [XcodeGen](https://github.com/yonaskolb/XcodeGen) only if you change the
  project's structure.

## The book folder

Each book is a plain folder that any program can read:

```
my-book/
  book.json        title, scale, and every capture with its pages, in reading order
  originals/       c0001.jpg, c0002.jpg, …   the untouched photographs
  pages/           c0001-L.jpg, c0001-R.jpg, c0002.jpg, …   the processed pages
  replaced/        whatever was retaken, reprocessed or removed
```

Books are kept in `~/Pictures/Copista` unless you choose another folder in Settings.

## Building

Open `Copista.xcodeproj` in Xcode and run the `Copista` scheme. From the command line:

```sh
xcodegen generate     # only after changing project.yml
xcodebuild -project Copista.xcodeproj -scheme Copista -configuration Release build
```

By default the app is signed to run locally, so no Apple developer account is needed. To sign with your own team,
copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and fill it in (it is ignored by git).

The processing lives in a Swift package, `CopistaKit`, with its own tests and a command-line tool:

```sh
cd CopistaKit
swift test
swift run -c release copista-cli cameras
swift run -c release copista-cli capture --out page.jpg            # --camera NAME: part of the camera's name
swift run -c release copista-cli process photo.jpg --book ~/Pictures/Copista/my-book --mode spread
swift run -c release copista-cli simulate folder-of-photos --book ~/Pictures/Copista/test   # automatic capture without a scanner
swift run -c release copista-cli export ~/Pictures/Copista/my-book --pdf my-book.pdf
```

A few tests run on photographs of real books, which are not in the repository; they are skipped unless the
environment variable `COPISTA_TEST_PHOTOS` names a folder that holds them. The detectors were tuned on a test
bench of such photographs, which is not included either.

`Tools/uvdoc-coreml` converts the UVDoc checkpoint to Core ML and validates the conversion against PyTorch.
`Tools/sons` makes the app's two sounds.

## Credits

- UVDoc: F. Verhoeven, T. Magne, O. Sorkine-Hornung, *UVDoc: Neural Grid-based Document Unwarping*,
  SIGGRAPH Asia 2023. MIT licence; the converted weights are bundled with their licence
  (`CopistaKit/Sources/CopistaKit/Resources/UVDoc-LICENSE.txt`).

## Licence

MIT: see [LICENSE](LICENSE).
