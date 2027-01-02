# 0042. A background pass loads Wikidata for the whole library

Status: Accepted

Date: 2026-11-14. Decided by whnr (Flo) in the 0.13.0 device notes.
Refined by whnr on 2026-11-15, before the build reached his phone.
Replaces the person facts rules of [0011](0011-composition-dates-from-musicbrainz-and-wikidata.md).

## Context

Person pages load Wikidata facts when the listener opens them.
Flo wants facts for every composer and performer, including people whose pages the listener never opens.
Facts of living people can change.

## Decision

- Look up every composer and performer of the library in a background pass, instead of waiting for page visits.
- Search by name to proceed without MusicBrainz IDs, at the cost of ambiguous matches that IDs can resolve.
- Ask about one person in each request instead of batching several people, because a mixed answer confuses the match.

## Consequences

- The person pass runs beside the MusicBrainz pass and can proceed without its results.
- The pass checks person facts again over time and keeps the listener's chosen matches.
- The person pass resumes from saved state after interruption.
- The dates of works keep the rules of 0011.
- See [Wikimedia person requests](../wikimedia-requests.md) for request tuning and refresh intervals.
