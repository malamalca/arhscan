<p align="center">
  <img src="docs/images/icon.png" width="96" alt="LidarScan app icon">
</p>

<h1 align="center">LidarScan</h1>

<p align="center">
  <b>Scan rooms with your iPhone. Get a colored 3D point cloud you can measure and draw from.</b>
</p>

<p align="center">
  <a href="https://github.com/malamalca/arhscan/actions/workflows/ci.yml"><img src="https://github.com/malamalca/arhscan/actions/workflows/ci.yml/badge.svg" alt="CI status"></a>
</p>

<p align="center">
  <img src="docs/images/home.png" width="230" alt="Home screen with New Scan and Saved Scans">
  <img src="docs/images/viewer.png" width="230" alt="Colored point cloud of a room in the 3D viewer">
  <img src="docs/images/height.png" width="230" alt="The same room colored by height">
</p>

<p align="center"><sub>App screens with a computer-generated demo room.</sub></p>

LidarScan uses the LiDAR scanner in iPhone Pro models to record existing rooms and buildings. Walk through a room, check the result on the spot and export it to your CAD, BIM or point cloud software. It is made for architects, surveyors and anyone who needs to capture a space before drawing it.

**Your scans stay on your devices.** There is no account, no upload and no tracking, and the app works offline.

## What it can do

### On the iPhone

- **Shows what you have covered.** Live colors mark gaps, first passes and surfaces seen from several angles, so you can fix holes before you leave.
- **Guides you while you scan.** It warns you when you move too fast, lose overlap or may have drifted. A live 3D map shows your path.
- **Handles windows.** It can detect glass, or let you mark it, and leave out everything behind it.
- **Lets you check the result right away.** Rotate the point cloud, view it from above and measure between two points.
- **Exports standard files.** Save E57 or LAS on the phone, with no computer needed.

### On Windows (optional)

- **Joins rooms** into one building using printed markers or matching surfaces. This feature is experimental.
- **Cuts sections** along any axis for floor plans and elevations.
- **Controls the detail** with point spacing from 5 to 50 mm.
- **Exports** the whole cloud or just the section as E57 or PLY.

## At a glance

| | |
| --- | --- |
| **Version** | 1.0.0, App Store release in preparation |
| **iPhone** | iPhone 12 Pro or later, Pro and Pro Max models, iOS 15 or later |
| **Windows** | 64-bit Windows, for the optional desktop app |
| **Range** | 0.25–5 m |
| **Export formats** | E57, LAS, PLY (Windows) and the original `.arhscan` recording |
| **Built with** | Flutter, Swift and ARKit, Python |

## Your first scan

1. Tap **New Scan** and allow camera access.
2. Point at a wall 1–3 m away and tap **Start scan**.
3. Move slowly and step sideways until most surfaces turn green.
4. Tap **Finish**, then open the scan from **Saved Scans**.
5. Tap the export icon and choose **E57** or **LAS**.

The [iPhone guide](docs/field/iphone.md) explains colors, glass and markers in detail.

## Get the app

LidarScan is not on the App Store yet. Until then, you can build it yourself:

- **iPhone:** follow the [Mac build guide](docs/development/mac.md). You need a Mac with Xcode.
- **Windows:** follow the [Windows setup](docs/field/windows.md#set-up), then double-click `Start LidarScan.cmd`.

## Good to know

Measurements are approximate and do not replace a professional survey. Check important dimensions with a tape or laser before you build. Glass, mirrors and shiny or very dark surfaces can leave gaps, and tall façades are usually out of range.

## Learn more

- [Scan on iPhone](docs/field/iphone.md)
- [Process scans on Windows](docs/field/windows.md)
- [Join several scans](docs/field/alignment.md)
- [Development and testing](docs/development/testing.md)
- [All documentation](docs/README.md)

Questions or problems? See the [support page](https://www.arhim.si/lidarscan/), email [lidarscan@arhim.si](mailto:lidarscan@arhim.si) or [open an issue](https://github.com/malamalca/arhscan/issues).

LidarScan is developed by ARHIM d.o.o. Read the [privacy policy](https://www.arhim.si/lidarscan/privacy.html).
