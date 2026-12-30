# BrakingNews

An iPhone app that shows how hard and how abruptly a car brakes, accelerates and turns.
It draws the last 30 seconds of acceleration (m/s², upwards) and jolt (m/s³, downwards),
with adjustable low-pass filters.

The phone can be in any orientation, but it must be fixed to the car.

## Setup

The Xcode project is not in the repository. It is generated from `project.yml` by
[XcodeGen](https://github.com/yonaskolb/XcodeGen).

You need Xcode, and an iPhone with iOS 17 or later for real measurements.

1. Install XcodeGen:

   ```
   brew install xcodegen
   ```

2. To run on an iPhone, create a file named `Local.xcconfig` next to `project.yml`:

   ```
   DEVELOPMENT_TEAM = <your Apple team ID>
   APP_BUNDLE_ID = <a unique ID, such as com.yourname.brakingnews>
   ```

   Git ignores this file, so your IDs stay private. Members of the Apple Developer Program
   find the team ID at <https://developer.apple.com/account> under Membership details.
   If you don't know yours, leave that line out and choose your team in Xcode, under
   Signing & Capabilities, after step 3.

   The Simulator doesn't need this file.

3. Generate the project and open it:

   ```
   xcodegen
   open BrakingNews.xcodeproj
   ```

4. Select your iPhone or a simulator and press Run. The Simulator has no motion sensors,
   so there the app shows a made-up ride.

## Changing the project

Run `xcodegen` again after adding, renaming or removing files, or after editing `project.yml`.

This overwrites `BrakingNews.xcodeproj`, including any settings changed in Xcode. Make lasting
changes in `project.yml`, or in `Local.xcconfig` if they are personal.

## Tests

Press Cmd-U in Xcode, with a simulator selected.
