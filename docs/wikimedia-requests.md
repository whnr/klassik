# Wikimedia person requests

Up to three person requests to Wikidata, Wikipedia and Commons run at once.
Each request asks about one person.
Requests start at a rate of at most 200 a minute.
After a throttle, one shared hold stops all new person requests.

Slow requests can delay the first composer portraits.
Concurrent requests let other composers load within the [Wikimedia API rate limits](https://www.mediawiki.org/wiki/Wikimedia_APIs/Rate_limits).
[API etiquette](https://www.mediawiki.org/wiki/API:Etiquette) prefers one request at a time.

The line "Requests go one at a time" in [ADR 0042](adr/0042-wikidata-pass-in-the-background.md) no longer describes the app. Its correction waits for whnr.

## Work articles

The About tab of a work shows the lead of a Wikipedia article.
Its requests share the limits, the pace and the hold of the person requests, and they run one at a time.
One round asks about up to 20 works: a search by MusicBrainz work ID (P435), their items, then their leads.
A round takes three requests, or four when some articles exist only in the fallback language.
Names can mix people up. An ID cannot mix up works, so one request can hold many.
A work whose ID MusicBrainz or the listener gives later waits up to one minute, so that one round asks about many.
An opened work goes into the next round. On a metered connection and in Low Data Mode only opened works go out.
The connection counts before each request of a round, not only before the round.
After a failed round the pass waits one minute, doubling up to one hour. An opened work does not end this wait.
After two failed rounds the opened works of the round go behind the others. They stay open on every connection.
Only an item whose kind (P31) is a musical work gives an article, and the page must name that item.
A search answer with more items than one page holds splits the round, so that no second item stays unseen.
Articles fall due after 365 days, and works without an article after 90 days, each up to 10 days earlier or later.
