<div align="center">

<img src="docs/ghost.gif" width="120" alt="The bax ghost, hopping and winking">

# bax

A coding agent with a ghost in it.

A native Mac app and a terminal tool, for any model you like.

**[Website](https://bax.adixlink.pl)** &nbsp;&nbsp; **[Download](https://github.com/ontoja/bax/releases/latest)** &nbsp;&nbsp; **[Guide](docs/guide.md)** &nbsp;&nbsp; **[Models](#pick-any-model)**

</div>

![Asked for a night theme, bax reads the page, edits two files and runs the tests](docs/code.gif)

Say what you want. bax reads your project, changes the files, runs the tests, and shows every line as it is written.

## Eight ghosts, one task

![Eight helpers split the launch of a cafe site and finish one after another](docs/haunt.gif)

Turn on **Haunt** and up to eight helpers split a big task, work at the same time and check each other.

## It remembers

![Notes on a bookcase, then the same notes as a graph](docs/brain.gif)

bax writes down decisions and fixes, and finds them again when they help. The notes are plain Markdown on your Mac, or in a folder you already have, such as an Obsidian vault.

## And more

<table>
<tr>
<td width="50%" valign="top"><img src="docs/models.gif" alt="The ghost jumps over suitcases with open models"><br><b>Models on your Mac</b><br>Pick one and see if it runs here, and how fast.</td>
<td width="50%" valign="top"><img src="docs/plugs.gif" alt="Services plug into a power strip"><br><b>Your apps, plugged in</b><br>Gmail, GitHub, Notion, Canva and more than 20 others.</td>
</tr>
<tr>
<td width="50%" valign="top"><img src="docs/creations.gif" alt="The ghost paints a page on an easel"><br><b>Designs and slides</b><br>bax draws them, and you move things by hand.</td>
<td width="50%" valign="top"><img src="docs/theme.gif" alt="The ghost's room turns from dark to light and back"><br><b>Night shift, day shift</b><br>The ghost's room, in dark and light.</td>
</tr>
</table>

bax also has its own browser, spoken conversations, group chats between sessions, scheduled tasks and control of other Mac apps. The [guide](docs/guide.md) covers all of it.

## Pick any model

| | |
|---|---|
| **Your API keys** | Anthropic, OpenAI, Gemini, OpenRouter, Groq, DeepSeek, xAI, Mistral |
| **Free** | 86 providers within their limits, a few without an account |
| **On your Mac** | 45 families of open models, without Ollama or another app |
| **Your own server** | anything that speaks the OpenAI API |

You can switch in the middle of a conversation, and one model can hand a subtask to another.

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 26 or later.

1. **[Download Bax](https://github.com/ontoja/bax/releases/latest)**: the file that ends in `.dmg`.
2. Open it and drag **Bax** onto **Applications**.
3. Open Bax from Applications. macOS stops it the first time: click **Done**.
4. Open **System Settings**, then **Privacy & Security**, scroll down to **Security** and click **Open Anyway** next to Bax. Confirm with your password.

You do steps 3 and 4 once for each version you download. macOS asks because Bax is not signed with a paid Apple developer account, so Apple has not checked it. If you would rather not skip that check, build Bax from the source below.

The first start helps you pick a model.

<details>
<summary><b>Build it yourself, step by step</b></summary>

You need about 3 GB of free space, plus room for Xcode. bax is tested on Apple silicon.

**1. Install Xcode.** Get it for free from the [App Store](https://apps.apple.com/app/xcode/id497799835) and open it once, so it can finish setting up. Then open the Terminal app and run:

```bash
sudo xcode-select -s /Applications/Xcode.app
sudo xcodebuild -license accept
```

Terminal asks for your Mac password and shows nothing while you type it.

**2. Install Rust.** Run this and press Return when it asks:

```bash
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
```

Then close Terminal and open it again.

**3. Download bax.**

```bash
git clone https://github.com/ontoja/bax.git
cd bax
```

**4. Build it.**

```bash
app/Scripts/build-app.sh --install
```

The first build takes about 3 minutes on an M4 and longer on older Macs. It is done when you see `Installed /Applications/Bax.app`.

**5. Open Bax** from Applications. macOS does not stop an app that you built yourself.

</details>

<details>
<summary><b>Only the terminal tool</b></summary>

This one needs Rust, but not the full Xcode. Apple's small command line tools are enough, and `xcode-select --install` adds them:

```bash
cargo install --path . --root ~/.local
```

Run it in the `bax` folder. If Terminal then says `bax: command not found`, add the folder to your path and open Terminal again:

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
```

</details>

<details>
<summary><b>Update</b></summary>

Quit Bax, download the new version and drag it onto Applications again. macOS may ask once more for the permissions you gave it.

If you built it yourself, run this in the `bax` folder instead:

```bash
git pull
app/Scripts/build-app.sh --install
```

Your conversations, notes and settings stay, because they are in `~/.bax`.

</details>

<details>
<summary><b>Something went wrong</b></summary>

| Message | What to do |
|---|---|
| `cargo: command not found` | Close Terminal and open it again. If it stays, repeat step 2. |
| `xcrun: error` or `requires Xcode` | Repeat the two commands from step 1. |
| `using Swift tools version 6.2.0 but the installed version is` an older one | Update Xcode in the App Store. |
| `No such file or directory` | Go to the folder first with `cd bax`. |

Something else? [Open an issue](https://github.com/ontoja/bax/issues) with the last lines from Terminal.

</details>

## License

MIT, see [LICENSE](LICENSE). Parts by others are listed in [THIRD_PARTY.md](THIRD_PARTY.md).

bax is an independent project. It is not affiliated with, endorsed by or sponsored by Anthropic, OpenAI, Google or any other company named here. Their names are used only to say what bax works with.
