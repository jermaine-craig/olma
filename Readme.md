# Olma

Olma is a free dictation app for Mac. Press a shortcut, speak, and your words appear in whatever app you are typing in.

Your voice never leaves your computer. Olma turns speech into text on your Mac, so it works offline and nothing is sent to a server.

Download it at [olma.app](https://olma.app).

## What it does

- **Dictation anywhere.** Hold the shortcut, talk, let go. The text lands where your cursor is: email, Slack, notes, a code editor.
- **Private by default.** Speech recognition runs on your Mac using Parakeet (through [FluidAudio](https://github.com/FluidInference/FluidAudio)). Recordings and transcripts stay on your computer.
- **Clean-up modes.** Olma can tidy what you said into an email or a note. This also runs on your Mac.
- **Cloud is optional.** If you prefer OpenAI's Whisper, you can add your own OpenAI API key. Olma only uses the cloud when you turn this on.

## What you need

- A Mac with Apple Silicon (M1 or newer)
- macOS 14 or later

## Build it yourself

You need Xcode and a few command-line tools:

```sh
brew install cmake libomp rust ruby
gem install xcpretty

git clone https://github.com/jermaine-craig/olma.git
cd olma
git submodule update --init --recursive

./run.sh build    # build only
./run.sh          # build and launch
./bundle.sh       # Release build, installed to /Applications
```

`bundle.sh` signs the app with your own Apple Developer ID if you have one. Without one, it falls back to a local signature that runs on your own Mac.

## Run the tests

```sh
xcodebuild test -scheme Olma -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build -clonedSourcePackagesDirPath SourcePackages \
  -skipPackagePluginValidation -skipMacroValidation
```

## Repo layout

```
Olma/              app code
  Engines/         speech-to-text engines (on-device Parakeet, optional OpenAI Whisper)
  Models/          recordings, modes, status
  Services/        transcription, clean-up, stats
  Utils/           keychain, logging, settings
  Indicator/       the floating recording pill
  Onboarding/      first-launch setup
OlmaTests/         unit tests
OlmaUITests/       UI tests
asian-autocorrect/ Rust spacing fixes for Chinese, Japanese and Korean text (submodule)
site/              the olma.app website (Next.js)
Scripts/           build, packaging and QA scripts
```

## Security

Please report security problems privately. See [SECURITY.md](SECURITY.md).

## Credits

Olma started as a fork of [OpenSuperWhisper](https://github.com/Starmel/OpenSuperWhisper), which is also MIT licensed. Thank you to its authors.

## Licence

MIT. See [LICENSE](LICENSE).
