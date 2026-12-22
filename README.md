# MasterEconomics

MasterEconomics is an early-stage **macroeconomic observability platform** built as a Rails 8 + SQLite application. It models the economy as a double-entry ledger of financial facts, grounded in Henry Dunning Macleod's *Principles of Economical Philosophy*. In this model **Credit is a first-class, exchangeable asset** (incorporeal wealth), created by mutual consent and recorded as two inverse quantities: a **Right of Action** held by the creditor and a **Duty to Pay** owed by the debtor. The long-term goal is a market barometer that exposes where obligations are concentrated against illiquid property.

## Status

This project is in an early foundation stage:

- Domain models, migrations, seeds, and RSpec model specs exist (31 examples).
- No controllers or UI yet beyond the Rails health check (`/up`) and default layout/PWA views.
- `config/routes.rb` defines only the health check route.
- The architecture and modelling notes under `docs/` are design documents, not implemented behaviour.

## Domain model

The database is a pure ledger of facts: amounts and dates are stored as numbers and dates, with interpretation left to the application layer (strings are limited to identity/label fields such as actor display names, account numbers, CUSIP identifiers, and day-count labels).

| Layer | Tables / models | Purpose |
| --- | --- | --- |
| Registry | `InstrumentRegistry` (`instrument_registry`), `LiquidityClassRegistry` (`liquidity_class_registry`), `AccountDirectionRegistry` (`account_direction_registry`) | Integer-coded taxonomy lookups (no string labels stored) |
| Identity | `Actor` (`actors`), `ActorProfile` (`actor_profiles`) | Legal/economic entities and their display names |
| Hub | `FinancialRecording` (`financial_recordings`) | Metadata hub for an act of mutual consent; links instrument type, liquidity class, and a `concrete_id` |
| Ledger | `LedgerEntry` (`ledger_entries`) | Raw double-entry lines: `recording`, `party` (Actor), `direction`, `value_units` |
| Instruments | `PromissoryNote`, `Bond`, `Check`, `BankDeposit` | Concrete contract tables referenced polymorphically-by-integer from the hub |

### Concerns

- **`Recordable`** (included in all four concrete instruments) adds `originate!(attributes, value_units:, liquidity_class_code:, debtor:, creditor:)`. Inside one transaction it creates the concrete instrument, the `FinancialRecording` hub, and two balancing `LedgerEntry` rows: a Right of Action (direction 1) for the creditor and a Duty to Pay (direction 2) for the debtor.
- **`Exchangeable`** (included in all four concrete instruments) treats production and consumption as market acts, not physical creation/destruction:
  - `produce!(market_price)` marks an instrument as offered for sale.
  - `consume!(buyer)` transfers the Right of Action ledger entry to the buyer (the purchaser).
  - `financial_recording` resolves the hub row for the concrete instrument via `InstrumentRegistry` codes.

### Key model behaviour

- `FinancialRecording#concrete` resolves the concrete instrument from `instrument_type.internal_code`: `10 => PromissoryNote`, `20 => Bond`, `30 => Check`, `40 => BankDeposit`.
- `Actor#property` sums `value_units` of the actor's Right of Action entries (direction 1).
- `Actor#duties_to_pay` sums `value_units` of the actor's Duty to Pay entries (direction 2). Obligations are tracked separately and never netted against property.
- `Actor#display_status` prints the actor's profile name, property, and duties to pay.

### Registry codes (seeded in `db/seeds.rb`)

| Registry | Codes |
| --- | --- |
| Instrument (`instrument_registry`) | `10` Promissory Note, `20` Bond, `30` Check, `40` Bank Deposit |
| Liquidity class (`liquidity_class_registry`) | `10` Demand Deposit, `20` Revolving, `30` Fixed Term |
| Account direction (`account_direction_registry`) | `1` Right of Action, `2` Duty to Pay |

## Setup

### Prerequisites

- Ruby **3.4.13** (see `.ruby-version`; the `Dockerfile` mirrors this version)
- SQLite (the `sqlite3` gem is bundled; no separate database server required)

### Setup

```bash
bundle install
bin/rails db:prepare
```

`bin/rails db:prepare` creates the SQLite databases (stored in `storage/*.sqlite3`), loads `db/schema.rb`, and runs the idempotent `db/seeds.rb` on a fresh database.

### Run the app

```bash
bin/dev
```

`bin/dev` runs the processes in `Procfile.dev` via Foreman: the Rails server and the Tailwind CSS watcher. The only route currently defined is the health check at `/up`.

Other useful `bin/*` scripts include `bin/rails`, `bin/rake`, `bin/setup`, `bin/rubocop`, `bin/brakeman`, `bin/importmap`, `bin/jobs`, and `bin/kamal`.

## Testing & quality

```bash
RAILS_ENV=test bin/rails db:prepare
RAILS_ENV=test bundle exec rspec
bin/rubocop
bin/brakeman --no-pager
bin/importmap audit
```

RSpec is the test framework (model specs live in `spec/models/`). RuboCop uses `rubocop-rails-omakase`.

### CI

`.github/workflows/ci.yml` runs four jobs on pull requests and pushes to `main`, each requesting Ruby 3.4 via `ruby/setup-ruby` (`.ruby-version` pins `ruby-3.4.13` locally, and `Dockerfile` mirrors it):

| Job | Command |
| --- | --- |
| `scan_ruby` | `bin/brakeman --no-pager` |
| `scan_js` | `bin/importmap audit` |
| `lint` | `bin/rubocop -f github` |
| `rspec` | `bin/rails db:prepare` then `bundle exec rspec` (job-level `RAILS_ENV: test`) |

## Project layout

```text
app/models/            Domain models, concrete instruments, and concerns/
db/                    Migrations, schema.rb, seeds.rb, Solid Cache/Queue/Cable schemas
docs/                  Architecture proposals, schema planning, model notes, datasets, To Do
lib/books/             OCR'd and fixed text of Macleod's Principles of Economical Philosophy
spec/                  RSpec helpers and model specs
bin/                   Rails and project binstubs
config/                Rails configuration, routes, deploy.yml (Kamal)
storage/               Local SQLite database files (generated)
```

`lib/books/` contains:

- `The Principles Of Economical Philosophy Vol. 1.md` and `Vol. 2.md` — raw OCR text.
- `The Principles Of Economical Philosophy Vol. 1_fixed.md` — cleaned text.
- `.The Principles Of Economical Philosophy Vol. 1.progress.json` — OCR-fixer progress/history state.
- `ocr_fixer.rb` — standalone helper script that uses a local OpenAI-compatible LLM endpoint to clean OCR text in chunks.

## Documentation index

- [`docs/macro_architecture_proposal.md`](docs/macro_architecture_proposal.md) — architectural blueprint and classical-economic foundation.
- [`docs/schema_planning.md`](docs/schema_planning.md) — database schema design and DDL rationale.
- [`docs/models/capital_and_profit.md`](docs/models/capital_and_profit.md) — Capital, profit, interest, and velocity modelling notes.
- `docs/models/bonds.md`, `docs/models/options.md` — placeholders for future model notes.
- [`docs/Datasets/datasets.md`](docs/Datasets/datasets.md) — catalogue of public macroeconomic datasets.
- `docs/To Do/` — topic notes and open questions (Credit, Capital, Property, Supply, Timing, Foreign Trade, Obligations, Demand).

## Deployment

A production `Dockerfile`, Kamal config (`config/deploy.yml`), and `.kamal/` hooks/secrets are present from the Rails 8 scaffold, along with Thruster. They still contain placeholder values (e.g. `your-user/master_economics`, `app.example.com`) and are **not configured** for a real environment.

## Contributing

- Keep design discussion in `docs/`; code should match the ledger-first, integer-coded registry approach.
- Run the RSpec suite and RuboCop before opening a pull request; CI runs Brakeman and `importmap audit` as well.
- The project is licensed under the Mozilla Public License 2.0 (see `LICENSE`).
