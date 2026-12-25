fastlane documentation
----

# Installation

Make sure you have the latest version of the Xcode command line tools installed:

```sh
xcode-select --install
```

For _fastlane_ installation instructions, see [Installing _fastlane_](https://docs.fastlane.tools/#installing-fastlane)

# Available Actions

## iOS

### ios gen

```sh
[bundle exec] fastlane ios gen
```

Regenerate the Xcode project from project.yml (xcodegen is the source of truth)

### ios signing

```sh
[bundle exec] fastlane ios signing
```

Install the App Store certificate and profiles on this Mac with rw-apple (CI runs the sync step in the workflow)

### ios build

```sh
[bundle exec] fastlane ios build
```

Build the App Store .ipa

### ios metadata

```sh
[bundle exec] fastlane ios metadata
```

Upload metadata only (no binary, no screenshots, no submit)

### ios release

```sh
[bundle exec] fastlane ios release
```

Build + upload binary + metadata to App Store Connect (no screenshots, does NOT submit)

### ios beta

```sh
[bundle exec] fastlane ios beta
```

Build + upload to TestFlight

----

This README.md is auto-generated and will be re-generated every time [_fastlane_](https://fastlane.tools) is run.

More information about _fastlane_ can be found on [fastlane.tools](https://fastlane.tools).

The documentation of _fastlane_ can be found on [docs.fastlane.tools](https://docs.fastlane.tools).
