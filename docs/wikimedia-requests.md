# Wikimedia person requests

The background pass follows [ADR 0042](adr/0042-wikidata-pass-in-the-background.md).

## Request limits

Up to three person requests to Wikidata, Wikipedia and Commons run at once, including page and picture requests.
Each request asks about one person.
Requests start at a rate of at most 200 a minute.
Slow requests can delay the first composer portraits.
Concurrent requests let other composers load within the [Wikimedia API rate limits](https://www.mediawiki.org/wiki/Wikimedia_APIs/Rate_limits).
[API etiquette](https://www.mediawiki.org/wiki/API:Etiquette) prefers one request at a time.
SPARQL requests for work dates keep their own 1.1-second pace.

The User-Agent names Klassik, its version, the GitHub project and the automated client (bot).
See the [User-Agent policy](https://foundation.wikimedia.org/wiki/Policy:Wikimedia_Foundation_User-Agent_Policy).
Action API requests carry `maxlag=5`, as the [maxlag manual](https://www.mediawiki.org/wiki/Manual:Maxlag_parameter) recommends for unattended work.

## Throttles and failures

A 429, a 503 with Retry-After or an Action API maxlag error starts one shared hold.
The hold stops all new person requests.
The hold lasts at least five seconds and honours Retry-After up to one hour.
The minimum wait doubles for consecutive throttles.
Concurrent answers to one throttle count once.
A 503 without Retry-After counts as a service failure.
A request that would wait over one minute fails without taking a turn.
The shared hold stays in force.

A failed person moves behind the other people of its kind and gets at most two tries per pass.
After two consecutive failures the pass waits one minute, doubling up to one hour for each later pause.
The pass waits longer if the shared hold requires it.

## Scheduling and refresh

The pass starts after the classical filter is set and runs beside the works pass.
The system can continue the pass in the background. Saved checks let the next pass resume.
It pauses without a suitable unmetered connection and checks again every 30 seconds.
Low Data Mode alone does not stop people lookups on an unmetered connection.

The first composers of Onboarding go first.
The queue takes composers before performers and new people before due people of each kind.
The most overdue checks come first. Unanswered picture requests get priority once their wait ends.
Shown performers without a previous check can move to the front.
The first composer lookups run three at a time, then two at a time. Performers and retries run singly.

People with a saved match keep that match on refresh.
Checks fall due after 30 days for living people, 365 days for people with a death year.
Unknown people fall due after 90 days.
A random spread of up to ten days in either direction prevents a whole library from falling due at once.
A failed check gets a due time without recording a new successful check.
Missing pictures wait one hour, doubling for each failed pass up to one day.
Missing page-view data makes a successful check due again after one day.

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
