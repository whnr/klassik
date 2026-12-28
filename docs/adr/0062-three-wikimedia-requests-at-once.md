# 0062. Up to three Wikimedia requests run at once

Date: 2026-12-28. Status: Accepted.
Replaces the rule "Requests go one at a time" of [0042](0042-wikidata-pass-in-the-background.md).

## Context

Flo on 0.32.0: "Looks like we're just looking up a single composer at a time. Making the initial fill of the composer list a couple too many seconds." He asked: "does wikidata allow us to fire multiple queries at once (eg five to fill the initial list) and then back off to a few less."

Wikimedia [limits its APIs](https://www.mediawiki.org/wiki/Wikimedia_APIs/Rate_limits) to 3 concurrent requests. [API:Etiquette](https://www.mediawiki.org/wiki/API:Etiquette) prefers one at a time, which is slower.

## Decision

Up to three person requests to Wikidata, Wikipedia and Commons run at once. After a throttle, one shared hold stops all of them.

## Consequences

The first composers appear sooner. The other rules of 0042 stay: one person for each request, and at most 200 requests a minute.
