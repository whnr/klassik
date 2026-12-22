# 0003. The classical filter uses the logic of Search

Date: 2026-10-17. Decided by Flo after testing 0.3.0. Rewritten in place at Flo's word on 2026-12-22.

## Context

A library holds classical and other music. Genre tags differ between sources: Presto writes "Classical > Orchestral". Composer and work tags also occur on pop albums. So one condition alone lets wrong albums in. Listeners meet conditions again in Search, so both places must read the same.

## Decision

- The filter is a list of conditions, joined by "and". A condition is a list of terms, joined by "or". Search works the same way.
- Terms: a genre, genre contains, genre does not contain, has a work, has a movement, has a composer. Text compares without case.
- "Does not contain" joins like every other term, also with "or".
- Default: genre contains "Classical", and has a work. When the library has a genre with "Klassik", the first condition also holds "Klassik".
- An album is classical if more than half of its tracks match. Then all its tracks count.
- An empty filter or an empty text matches nothing, so a half-typed term does not let the whole library in.

## Consequences

- The filter stays on the device.
- A library without WORK tags starts empty with the default. The filter page shows how many albums each condition leaves, so the listener sees the cause and can remove it.
- The filter cannot say "(A and B) or (C and D)".
