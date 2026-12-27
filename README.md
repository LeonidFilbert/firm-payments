# Firm payments

A Rails API with one endpoint. `POST /bulk_payments` lets a firm pay many other firms in one request, all or nothing: either every payment is recorded and every balance moves, or nothing is written.

## Run it

You need Ruby 3.3.14 and Docker.

```sh
git clone <this repo> firm-payments
cd firm-payments
bin/setup
```

`bin/setup` installs the gems, starts Postgres 17 on port 5433, creates and seeds the databases with the brief's three firms, and leaves the server running on port 3000. Pass `--skip-server` if you don't want the server.

Then send the brief's sample request from another terminal:

```sh
curl -i localhost:3000/bulk_payments -H 'Content-Type: application/json' -d '{
  "payer_firm_uuid": "3f1c9a2e-7b4d-4c1e-9a55-2d8e6f0b7c41",
  "payments": [
    { "amount": "6250", "payee_firm_uuid": "e5f18b3c-2a9d-4c07-8e6b-1d4a7f9c3b25", "description": "Overflow returns, August 2026" },
    { "amount": "5800.5", "payee_firm_uuid": "e5f18b3c-2a9d-4c07-8e6b-1d4a7f9c3b25", "description": "Amended returns, August 2026" },
    { "amount": "1200.75", "payee_firm_uuid": "8b2e4c71-0d3a-4f6e-b1c9-5a7d2e9f4c10", "description": "Bookkeeping cleanup, 3 clients" }
  ]
}'
```

You get a 201 with the new payment ids and `"payer_balance": "36748.75"`. Send it three more times and the fourth is a 422, because the money has run out. `bin/rails db:seed` puts the balances back.

### Without Docker

Point the app at any Postgres whose user can create databases, and skip `bin/setup`:

```sh
export DB_HOST=localhost DB_PORT=5432 DB_USERNAME=you DB_PASSWORD=secret
bundle install
bin/rails db:prepare
bin/rails server
```

### Checks

`bundle exec rspec` runs the specs. `bin/ci` runs them along with RuboCop, Brakeman and bundler-audit (it calls `bin/setup`, so it needs Docker).

## Responses

| Status | When | Body |
|---|---|---|
| 201 | Every payment was made | `{"payment_ids": [1, 2, 3], "payer_balance": "36748.75"}` |
| 422 | The body parsed, but the request can't be honoured | `{"error": "insufficient funds"}` |
| 400 | The body isn't valid JSON | empty |

Unknown firms are a 422 too, not a 404. The uuids arrive in the body, so that's a body failing validation. The error names every uuid that wasn't found.

## How it works

The controller parses the body, calls `CreateBulkPayment` and renders. The service validates everything it can before touching the database, then does three things in one transaction:

1. **Lock.** `SELECT ... ORDER BY id FOR NO KEY UPDATE` on the payer and all the payees.
2. **Move the money.** One `UPDATE ... FROM (VALUES ...)` with a row per firm. The payer is a negative delta, and payees are folded first, so a firm paid twice is one row here and two rows in `payments`.
3. **Record the payments.** One insert.

A firm's row updates only if its new balance fits between zero and the largest value the column holds. If the payer is missing from `RETURNING`, that's insufficient funds. If a payee is missing, its balance would have gone over the maximum. Either one raises before the insert and the transaction rolls back.

The guarded update decides whether a request is affordable. The database constraints are the floor under it, not the decision: they turn a bug, or a write that never went through the service, into a loud failure.

### Why the separate lock

I compared nine versions of this against three failures: a lost update, a negative balance, and a deadlock between requests that share firms. Wrapping a read and a write in a transaction isn't enough on READ COMMITTED. Two $0.60 payments from a firm holding $1.00 both went through.

A single guarded `UPDATE` fixes the money but not the deadlocks, even with the list sorted by id. Postgres locks rows in whatever order the plan visits them, and with 50,000 firms the plan switched from following the list to scanning the table at 223 rows. I ran a 250-firm request against a 2-firm one, 400 rounds each way, with the timing set up to collide:

| | Rounds that deadlocked |
|---|---|
| Sorted list, no separate lock | 156 of 400 |
| Sorted list, separate lock first | 0 of 400 |

Putting the lock in a CTE also avoids the deadlock, but only while the update still references it. Drop that reference in a refactor and Postgres silently drops the lock. It also checks the balance as it was before the wait, so it can deny a payment when the money has already arrived.

`FOR NO KEY UPDATE` is the lock a balance update takes anyway. `FOR UPDATE` would also block the foreign key check of any other transaction inserting payments for the same firms. SERIALIZABLE would be correct too, but conflicts come back as errors and need retry logic. Here the rows are known up front, so waiting is simpler.

### Money

Amounts are strings in the API and integer cents everywhere else, with no floats in between. The parser works on the digits as text. `sanitize_sql_array` quotes the integers into the SQL text; these aren't bind parameters.

One rule for amounts: digits, optionally a dot and one or two digits, no leading zeros unless the integer part is a single zero, no sign, no spaces, no exponent. Zero is rejected.

### Schema

The columns and types are the brief's. The constraints are mine: a unique index on `firms.uuid`, foreign keys from `payments` to `firms`, `NOT NULL` everywhere, and checks that balances are never negative and amounts are always positive.

## Assumptions

- **At most 1000 payments per request.** The number is mine, not the brief's. The count decides how many rows get locked and for how long, so more than that is a 422 before any database work.
- **An empty payments list is a 422.** The brief doesn't say, and a request that pays nobody is more likely a client bug than something to answer with a 201.
- **Body size is a separate limit, and it isn't in the app.** A huge body does make the locks last longer: 1000 payments took 46 ms with 10-byte descriptions and about 1.6 s with 100 KB ones. The app can't see the body until it has already read it, so I'd stop this at the proxy.
- **A firm can't pay itself.** It would move no money and only record something that never happened. It would also let the guard check a net amount that's smaller than what was asked for.
- **uuids match in any case.** A uuid is case insensitive by its own format, so the lookup is too. The service lowercases its input, which assumes the stored uuids are lowercase. The real fix would be a `uuid` column, but the brief fixes it as text.
- **Empty descriptions are fine,** and nothing gets trimmed. The brief says the field is a description and never says it has to say anything. It's the first validation I'd add if the product wanted it.
- **The endpoint reads the raw body.** Rails drops `null` entries from arrays in its own parsed copy, so a request for three payments could have come back 201 having made two.
- **The content type isn't checked.** Valid JSON sent as `text/plain` is accepted. That's a decision, not an oversight.
- **Rails parses a JSON body too, for its request log,** before the action runs. It swallows a parse error there, so the 400 always comes from the action itself.

## How I know it works

There are 130 specs. Every spec for a denied request checks that nothing was written, as well as the reason. The concurrency specs use real threads on separate connections, which is all Postgres sees of separate app instances.

To check the specs themselves, I broke the service in seven ways and ran them against each copy. Every one is caught:

| Broken on purpose | Specs that caught it |
|---|---|
| No separate lock | lock and statement order; a credit that commits during the wait; firms paying each other (a race, so 17 runs out of 20) |
| Lock taken in the wrong order | lock and statement order; the order payees are named in an error |
| `FOR UPDATE` instead of `FOR NO KEY UPDATE` | lock and statement order |
| No lower bound in the guard | total over the balance; both limits exceeded; total too big for an integer; same money spent twice |
| No upper bound in the guard | payee over the maximum; both limits exceeded (both fail with a `RangeError` instead of a denial) |
| No check for a payee missing from `RETURNING` | payee over the maximum |
| Payees not folded | two payments to one firm; one firm in two letter cases; the 1000-payment request |

## Issues I ran into

- **The wrong Postgres.** The generated `database.yml` has no host and no port, so the app was quietly using a Postgres that happened to be running on my machine. Nothing would have caught it until someone cloned the repo somewhere else.
- **A flagged Ruby.** The version the project started on had a known vulnerability, and the generated CI security scan would have failed on it.
- **Floats lose cents.** Multiplying by 100 in floating point gets `"19.99"` and `"1.15"` wrong by a cent. Both are in the parser's spec table.
- **A flaky spec, misdiagnosed once.** The spec for a credit that commits during the lock wait polls Postgres until the request is blocked. It also failed for two broken copies it had nothing to do with, which gave it away. My first fix, blaming Postgres for caching `pg_stat_activity`, made it fail every time. The test log then showed `CACHE` on every poll: Rails' query cache kept returning the first answer. With the poll uncached it passed 15 runs out of 15 under load.

## What I'd do next

- **Idempotency keys.** A client that times out and retries pays twice. This is the biggest gap, and it needs somewhere to store the key, which the fixed schema doesn't have.
- **Authentication.** Right now anyone who knows a firm's uuid can spend its balance.
- **A `uuid` column** for `firms.uuid`, and `bigint` for balances, which currently stop at $21,474,836.47.
- **A request size limit** at the proxy.

## How I used AI

I used one tool, Claude Code, for the whole project. I made the design decisions and it wrote the code, specs and experiments in small steps that I reviewed, each step its own commit, so the history reads as the record of the work. When I wasn't sure, I asked for options and measurements before choosing. The locking design came out of that. `CLAUDE.md` has the working rules, and the exported session transcripts are in `ai-logs/`.

The branch also went through Claude Code's multi-agent review, which reported seven findings. All seven held up when checked against the running code, apart from one detail.

Fixed:

- production inherited the development database defaults
- a list of only `null` entries got the wrong error
- huge amounts were converted to integers before their length was checked
- CI never ran the specs
- a uuid in uppercase was treated as an unknown firm

Left on purpose:

- descriptions have no length limit, for the reason under body size above
- `bin/setup` always needs Docker, which is why there's a path without it

## Two quick questions

How much time did you spend on this task?

- [ ] Less than 3h
- [ ] 3h to 6h
- [x] More than 6h (about 7 to 8 hours over two days with breaks, a third of it on the concurrency work and the review fixes)

How proud are you of your work?

- [x] Very proud
- [ ] Fairly proud
- [ ] Good enough
- [ ] Somewhat disappointed
