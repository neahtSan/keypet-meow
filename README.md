# KeyPet

A tiny desktop pet for macOS that counts your key presses. It floats above your windows, reacts on every key, shows your live typing speed, and keeps daily, weekly and monthly stats.

![icon](icon.png)

## Install

### From the .dmg

1. Download `KeyPet.dmg` from the Releases page and open it.
2. Drag **KeyPet** onto **Applications**.
3. KeyPet isn't notarized by Apple, so macOS blocks the first launch. Open it once, then go to **System Settings > Privacy & Security** and click **Open Anyway**. You can also run this in Terminal instead:

   ```sh
   xattr -dr com.apple.quarantine /Applications/KeyPet.app
   ```

### From source

You need macOS 13 or later and the Xcode Command Line Tools. If `swiftc` isn't found, install the tools with `xcode-select --install`.

```sh
git clone https://github.com/neahtSan/keypet-meow.git keypet
cd keypet
./build.sh install
```

`./build.sh install` builds `KeyPet.app`, copies it to `/Applications` and opens it. If you only want to build it, run `./build.sh` and then `open KeyPet.app`. To make the .dmg yourself, run `./build.sh dmg`.

### Allow Input Monitoring

KeyPet only counts key presses. It never records which keys you press, and nothing leaves your Mac.

1. On first launch, macOS asks for permission. You can also open **System Settings > Privacy & Security > Input Monitoring**.
2. Turn on **KeyPet**.
3. Quit KeyPet and open it again.

If you rebuild without a code-signing identity, the build is ad-hoc signed, and macOS may ask for permission again. If the counter stays at 0, remove KeyPet from that Input Monitoring list, add it again, and relaunch.

## Use

- **Drag** the pet to move it.
- **Click** the pet to open Settings.
- **Resize** it with the −/+ buttons that show on hover, or by scrolling or pinching over the pet.
- **Pick your own pet** in Settings with any PNG or GIF. You can set a second image that shows while a key is pressed.
- **Skins**: KeyPet starts with the pwee skin. Save your current images under a name, and switch between sets later.
- **Press animations**: squash, bounce, shake, pop, or "โหด" mode, where the pet yells at you based on your speed. You can edit the yell lines in Settings.
- **Stats**: daily, weekly and monthly charts.

## Your data

Everything stays in `~/.keypet/`: your images, saved skins, and `keypet.sqlite` with the daily counts. Settings live in the `local.keypet` defaults domain.

To uninstall, run:

```sh
rm -rf /Applications/KeyPet.app ~/.keypet
defaults delete local.keypet
```

## License

MIT
