# Coding standards

The review reads this file. The implementer need not read it first.

## Layout citations

- A `Klassik/Layout.swift` citation names the specimen rule that the value comes from.
- Another rule with an equal value is not a source.
- When a rule leaves the specimen, a view that still uses its constant gets a literal. The literal and its reason go into `scripts/layout_literals.txt`.

Why: `scripts/layout_tokens.py --check` passes on a wrong citation that has an equal value. Only review catches it.

## Swift

The formatter and the scripts check none of these rules. Only review catches a break.

1. **Files.** One area in one file. A view that two areas use has its own file with its name. Above about 600 lines, the review asks for a split. `Klassik/Layout.swift` is exempt: the layout scripts read that one file.
2. **Types before flags.** Two or more kinds are an enum. No flag parameter and no English word stands for a kind.
3. **One rule, one place.** A tag, an ID or an error is read by one function. Callers never parse it.
4. **Seams.** A module takes its server, clock, files and settings from outside. A protocol needs two adapters, and a test fake counts as one.
5. **Interface.** A caller never needs an order of calls. If an order matters, one function does all of it.
6. **Errors.** One function decides: cancelled, no answer, refused, or a device failure. `try?` needs a comment that says why the loss is harmless.
7. **Stored state.** JSON files go through the one file module. Each setting is in the one list, with its place in the backup. The module and the list do not exist yet. Until they do, a store writes its own file with `.atomic`, and rule 6 covers a failed write. A new setting that belongs in the backup goes into the key list in `Klassik/Backup.swift`.
8. **Threads.** `Mutex` guards shared state. `NSLock` and `@unchecked Sendable` need a comment with the reason. Render code need not use `Mutex`, but its lock still needs the comment that says what it protects.
9. **Force unwrap.** Allowed for a constant that a test covers, such as a fixed URL. Never for data from a file or a server.
10. **Shared views.** Before a new row, button or sheet, look for the shared one. The review names the shared view that a copy repeats.
11. **Names.** Types use the words of `CONTEXT.md`.
