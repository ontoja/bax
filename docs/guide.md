# Guide

Everything bax does, in detail. For a quick look and the installation, see the [README](../README.md).

- [In the terminal](#in-the-terminal)
- [Free models](#free-models)
- [Connected services](#connected-services)
- [Keys for your projects](#keys-for-your-projects)
- [Sessions that talk to each other](#sessions-that-talk-to-each-other)
- [Group chats](#group-chats)
- [Effort, Haunt and Deep research](#effort-haunt-and-deep-research)
- [Designs and slides](#designs-and-slides)
- [Skills and projects](#skills-and-projects)
- [Side chat and suggestions](#side-chat-and-suggestions)
- [Scheduled tasks and worktrees](#scheduled-tasks-and-worktrees)
- [Pictures and notifications](#pictures-and-notifications)
- [Using your Mac](#using-your-mac)
- [Talking](#talking)
- [Going back](#going-back)
- [Commits and pull requests](#commits-and-pull-requests)
- [Modes](#modes)
- [Commands](#commands)
- [Second brain](#second-brain)
- [Desktop app](#desktop-app)
- [Files](#files)
- [Checks](#checks)

## In the terminal

```bash
bax                                  # start, the first time with a short introduction
bax -onboarding                      # show the introduction again
bax -c                               # continue the latest conversation in this folder
bax -p "what does this project do?"  # answer once and exit
bax login anthropic                  # save an API key in the macOS keychain
bax free                             # list providers with free models
bax login kilo                       # turn on one that needs no account
bax pull                             # list models that run on this Mac
bax pull qwen3.5-9b                  # download one, then bax -m local/qwen3.5-9b
bax remove qwen3.5-9b                # delete it again
bax provider add local http://localhost:11434/v1
bax brain connect ~/Notes
bax mcp add files -- npx -y some-mcp-server
bax mcp connect                      # list the built-in services
bax mcp connect notion               # sign in to one in the browser
```

API keys are also read from variables such as `ANTHROPIC_API_KEY`, `OPENAI_API_KEY` and `GEMINI_API_KEY`.

## Free models

Free models in Settings lists 86 providers that cost nothing within their limits: a few work without an account, most need a free key, some give a starting credit, and seven run on your Mac. In the terminal, use `bax free` and `bax login <name>`. When a provider also sells models, bax shows only the free ones.

The model library has 45 families of open models that run right in bax, without Ollama or another app. For every size it says whether it runs on your Mac and how fast. The files come from Hugging Face at a pinned revision and are checked with SHA-256; the engine is llama.cpp. It starts with the first message and stops after five minutes without use. `scripts/library.py` builds the list again.

The list is in `src/provider/free.json`. It started from [nejib1/Free-LLM](https://github.com/nejib1/Free-LLM) (MIT) and was checked in December 2026.

## Connected services

bax knows 27 services, such as Gmail, Google Calendar, Google Drive, Higgsfield, GitHub, Notion, Linear and Canva. Connect one under Plugs in the app or with `bax mcp connect <name>`. The browser opens, you sign in, and the tools are ready for the next message. Sign-ins are kept in the macOS keychain.

- Google asks for one short setup the first time, for free, and it then covers Gmail, Calendar and Drive. bax opens Google's personal setup page, you agree to the policy, press Continue and then Download JSON. bax picks the file up from Downloads, keeps it in the keychain, moves the download to the Trash and opens the normal sign-in. Only the Google account that made the setup can sign in. If the file is somewhere else, pass it yourself: `bax mcp connect gmail --client-file client.json`.
- GitHub uses the account from the `gh` command, or a token you paste.
- When a server has a lot of tools, the model searches them instead of getting the whole list with every message.

Roblox Studio connects by itself. When it is installed, bax uses the `StudioMCP` program that comes with it, and works with the place you have open. Turn it off under Plugs or with `bax mcp remove roblox-studio`.

Pictures from MCP tools, such as a screenshot of your game from Roblox Studio, go to the model and show up in the conversation. Up to six from one answer are put on one sheet. A model that cannot see pictures gets only the text.

## Keys for your projects

When a project needs an API key or a password, bax asks for it in a window. You paste the value, bax writes it to the env file the project reads, such as `.env`, `.env.local` or `.dev.vars`, and the model only learns that it is there. The value does not go into the conversation, the session file or a message to a model.

- One window can ask for several keys. Leave a field empty to give only some of them. Later hides the window, Skip tells the model to go on without the key.
- If git does not ignore the file yet, bax adds it to `.gitignore`. If git already tracks it, bax warns you.
- Afterwards the value is covered in everything the model reads: files, command output, web pages and MCP answers show `«OPENAI_API_KEY hidden by bax»`. The names and files are listed in `~/.bax/secrets.json`, without the values.
- This covers keys you gave through the window. Other lines in the same file stay readable. Pictures are not covered, and a command that encodes a key on purpose can still get around it, so read commands before you allow them.

## Sessions that talk to each other

In the app every conversation knows about the others. Say "tell the session where we build the website that the prices changed" and bax finds it, writes to it and waits for the answer. The other session works in its own folder with its own history, and you watch the exchange as a card in the conversation. Its questions show up where you are.

- A session that is asked never gets more freedom than the one asking. If you chose `ask` here, the other session also asks, even if it was set to `auto`.
- A session that is answering cannot write to a third one, and one request can send at most 8 messages.
- Stopping here also stops the work it started there.

## Group chats

"New group chat" joins 2 to 6 conversations into one, and so does dragging one conversation onto another in the list. Everyone answers in turn. Write `@` and pick a name to ask only one of them. They may also write to each other, up to 8 messages for each message of yours, and Stop interrupts them. The old conversations stay where they were and remember what the group said.

## Effort, Haunt and Deep research

The Effort button opens a slider with the levels the chosen model supports.

- **Haunt** splits a big task between many helpers, in phases, and has other helpers check the result. Switch it on next to the slider, or write `+haunt` in a message to use it once.
- **Deep research** sends helpers to search the web, compares what they found and writes a report with sources. Pick it under + or start a message with `/research`.

Both use many more tokens than a normal message. Helpers that only explore can use a cheaper model, which you choose in Settings, under Models.

## Designs and slides

Ask for a screen, a page or a prototype, or start with `/design` or `/slides`. The result opens beside the conversation as a creation you can edit by hand: move, resize, retype and restyle elements, change the order in the list of layers, or comment on an element and send the comment to bax. Every change is a version you can go back to.

Screens stand on one canvas, in named groups and on separate pages. The bar at the bottom has the tools: select (V), move around (H), text (T), screen (F), sticky note (S), pen (P), shapes (R, O, L) and Ask bax. Sticky notes are for you and bax, they never appear in the finished design. The play button above a screen opens the preview from that screen.

Designs, browser pages, files, changes and the side chat are tabs beside the conversation. Each can also open in its own window.

Export a design as HTML, PDF or PNG, and slides also as PowerPoint. PowerPoint gets editable text, shapes and pictures, but it can look a little different from the page. Publish puts it on your account through a connected MCP server that can host pages. bax asks before it does.

## Skills and projects

A skill is a folder with a `SKILL.md` file in `~/.bax/skills` or `.bax/skills`. bax sees the name and the description of each one and reads the rest when it fits the task. You can also call it with `/name`. Skills in the common `SKILL.md` format work as they are: `/migrate` or the Skills page copies the ones in `~/.claude/skills`.

A project keeps conversations, files and instructions together. bax follows the instructions in every conversation of the project and reads the files when they matter. A project with a folder starts Code sessions there, one without a folder starts chats. Projects are in the app only.

## Side chat and suggestions

`/btw` or ⌘; asks something on the side. bax sees the conversation, and nothing you ask there is added to it. After a reply bax suggests your next message, and Tab accepts it. That uses a few tokens, and you can turn it off in Settings, General.

## Scheduled tasks and worktrees

Scheduled runs a task once, every hour, every day, on weekdays or every week, each time in a new conversation. The Mac has to be on and bax open, with or without a window. A time that passed while bax was closed runs once when it opens again. A single task that is more than seven days late does not run. A task that needs your OK waits for it and sends a notification.

Turn on Worktree under the message field to work in a separate copy of the repository, on its own branch from the last commit. The copies are in `~/.bax/worktrees`. Uncommitted changes and files that git ignores do not come along. When you delete the session, a copy without unsaved work goes to the Trash, and commits that are not merged stay on their branch.

## Pictures and notifications

In the app, paste a screenshot with ⌘V, drop a picture on the message field or pick one with +. A message can have up to 8 pictures. bax shrinks them to 2000 pixels, keeps them in `~/.bax/shots` and sends them to the model with your text. A model that cannot see pictures gets only the text, and bax tells you.

macOS shows a notification when bax finishes or needs your OK while you are not looking at that session. Click it to open the session. Turn them off in Settings, Notifications.

## Using your Mac

bax can work in other apps: it opens one, reads its window, clicks, types and scrolls. While it does, the edges of the screen glow, bax moves its own pointer with a small ghost, and a bar at the bottom shows the current step. Esc or Stop ends it at once.

- Settings, under Computer and browser, has four choices: ask once per conversation, ask once per app, don't ask, or never. Terminals and System Settings ask every time, and password apps stay closed to bax.
- macOS has to allow Bax under Accessibility and Screen Recording. The same page has buttons for both.
- Only the app in use is in the screenshots, and they go to the model you chose.

## Talking

The waveform button next to the microphone starts a spoken conversation. Speak, pause, and bax answers aloud. Start talking to interrupt it, or say "stop". The voices are the ones in macOS and cost nothing. An OpenAI voice is available in Settings, Voice, and is billed to your own API key.

## Going back

Point at one of your messages and click the arrow. You can go back with the files, go back and keep the files, or start a second version of the conversation from there. bax restores files it edited itself. A file that changed later outside the conversation stays as it is, and so do files changed by shell commands.

## Commits and pull requests

The Changes tab has a Commit button. bax writes the message, you edit it, choose the files and the branch, and confirm. Files that may hold secrets are not selected. With a GitHub remote and the `gh` command, the same window can push and open a pull request.

## Modes

Shift+Tab switches between them.

| Mode | What it does |
|---|---|
| Knock first (`ask`) | reads freely, asks before edits and commands |
| Take the pen (`edits`) | edits files in the folder, asks before commands |
| Just looking (`plan`) | reads only |
| No brakes (`auto`) | never asks |

`/mode` and `--mode` take the short name in brackets.

## Commands

`/help` shows all of them. The main ones: `/model`, `/diff`, `/settings`, `/system`, `/brain`, `/remember`, `/resume`, `/compact`, `/migrate`.

Your own commands are Markdown files in `~/.bax/commands` or `.bax/commands`. `$ARGUMENTS` is replaced by what you type after the command.

bax reads instructions from `BAX.md` only. `/migrate` copies `CLAUDE.md`, `AGENTS.md`, `GEMINI.md` and the commands and skills in `.claude` into its own files and leaves the originals alone.

## Second brain

bax searches the notes when they can help, saves decisions and fixes on its own, and says so in one line. If the folder has `BRAIN.md`, `BAX.md`, `CLAUDE.md` or `AGENTS.md` at the top, bax follows it as the rules for notes.

Folders with "private" or "prywat" in the name are off limits after `bax brain connect`. The list is `exclude` under `[brain]` in `~/.bax/config.toml`. File tools refuse them, and on macOS shell commands run in a sandbox that blocks them. MCP servers are separate programs, and this block does not cover them.

## Desktop app

`app/` holds Bax for macOS 26 and later, written in SwiftUI. It starts the same engine with `bax serve` and talks to it over JSON lines, so conversations, keys, models and the brain are shared with the terminal.

The app gives the model its own browser. It reads pages as text with numbered elements, clicks and types in several steps at once, takes screenshots and reports console errors, while you watch it live next to the conversation. It asks before it opens or uses a new site and leaves passwords and card numbers to you.

The browser rests when you cannot see it: when the window is covered or minimised, or when you open another conversation. The page stops using the processor after a moment, and after five minutes its memory is freed. It loads again when you come back. A page where you typed something stays in memory, and one that plays sound or video keeps running. bax can still use the browser while it rests.

[Install](../README.md#install) shows how to get it.

- The first start opens a short introduction: wake the ghost and walk with it through the theme, outfit, model, permissions, notes and shortcuts. Skip it at any time, and open it again in Settings, under About, or in the Help menu.
- A new session opens in the ghost's room. Point at a thing and the ghost walks to it: the bookcase opens the brain, the computer changes the model, the lamp switches light and dark, the door changes the permission mode, and in chats a mirror leads to the outfits. The window shows the time of day, and it snows in winter. The ghost goes to the computer while you type.
- Code sessions work in a folder. Chat sessions have no folder, file tools or shell, only the brain, the browser and MCP servers.
- Terminals (⌃`), files (⇧⌘F) and changes (⇧⌘D) open as tabs beside the conversation. + opens another terminal. Comment on a line of a change and send the comments to bax together.
- Projects stand on a street: a house gets taller and lights more windows as its conversations add up, and smokes while bax works there. Skills are cards that turn over when you switch them off. Scheduled tasks are clocks along one day, with the sun or the moon at the current time.
- The Brain page shows notes as a bookcase with a list, or as a graph. Every shelf is a folder and every book a note. Pick one of six graph layouts in Settings, under Brain.
- Several sessions can run at once. The session list shows which ones work and which wait for an answer.
- ⌘K searches sessions, notes, commands and actions, and shows what is inside before you open it. Tab changes the type, / lists commands. It also switches the model, permissions, effort and theme. Accents and case do not matter, and the first letters of words work too: `ngc` finds New group chat.
- ⌘F finds text in the open conversation, ⌘G and ⇧⌘G move between matches. A session opened from a ⌘K text match starts at that word.
- Archive takes a session out of the list without deleting it. Right-click a session, or open More, then Archive, to bring sessions back or put away the ones not touched for 30 days. Writing in an archived session restores it.
- ⌘N starts a session, ⇧Tab changes the mode, Esc stops, ⌥⌘P shows the details panel.
- Settings keeps its sections in a list with a search field that jumps to a single setting.
- Usage in Settings shows the last 30 days as a chart, the whole year by day, week or in total and tokens by model. Counting starts with this version.
- Usage also shows what API keys cost this month, by model, and takes an optional monthly limit. bax tells you at 80% and at the limit, and can pause API keys there. The terminal follows the same limit (`budget` and `budget_stop` in `config.toml`). Costs are estimates from the list prices on [models.dev](https://models.dev), refreshed once a week when a key is connected. Free tiers and discounts are not taken off, and your own servers have no price.
- The ghost can wear a hat and reacts when tests pass or fail. Two extras are off until you switch them on in Settings: a ghost in the menu bar, under Appearance, and a quick window, under General, that opens over any app with ⌥⇧Space.
- Once a day the app asks GitHub for the newest version of bax and shows a card at the bottom of the sidebar when there is one. The card has a download button. Conversations and files are not part of that request. Switch it off in Settings, under About.
- Undo restores the files edited in the last turn. It does not cover files changed by shell commands.

## Files

Everything is in `~/.bax`: `config.toml`, `system.md` (your own system prompt), `BAX.md`, `tasks.json`, `commands/`, `skills/`, `projects/`, `artifacts/`, `worktrees/`, `sessions/`, `usage.jsonl` (token counts and costs), `prices.json` (model prices), `secrets.json` (names and files of the keys you gave, without the values), `checkpoints/` (files before each change) and `brain/`. Set `BAX_HOME` to use another folder.

## Checks

```bash
scripts/check.sh
```

This runs the formatter check, the engine tests and the app tests. The app tests start the real engine with an empty temporary folder and a fake model, so they need no keys and touch none of your data. `python3 -I scripts/prices.py` renews the built-in price list.
