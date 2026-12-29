# Wikimedia person requests

Up to three person requests to Wikidata, Wikipedia and Commons run at once.
Each request asks about one person.
Requests start at a rate of at most 200 a minute.
After a throttle, one shared hold stops all new person requests.

Slow requests can delay the first composer portraits.
Concurrent requests let other composers load within the [Wikimedia API rate limits](https://www.mediawiki.org/wiki/Wikimedia_APIs/Rate_limits).
[API etiquette](https://www.mediawiki.org/wiki/API:Etiquette) prefers one request at a time.

The line "Requests go one at a time" in [ADR 0042](adr/0042-wikidata-pass-in-the-background.md) no longer describes the app. Its correction waits for whnr.
