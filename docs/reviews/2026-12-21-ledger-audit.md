# Ledger Domain & Schema Audit — 2026-12-21

**Ticket:** `docs/planning/lanes/maintenance/tickets/active/T-5003.md`  
**Branch:** `swarm/maintenance-1`  
**Scope:** Read-only review of `app/models/**`, `db/schema.rb`, `db/migrate/**`, `db/seeds.rb`, `spec/**`, `docs/macro_architecture_proposal.md`, `docs/schema_planning.md`, `docs/models/*.md`, `docs/To Do/**`, `config/database.yml`, `config/routes.rb`, and `app/controllers/application_controller.rb`.  
**Basis:** Current working tree. The tree includes whitespace-only RuboCop autocorrect in several models/migrations/schema files plus the concurrent T-5000/T-5001 changes (`db/seeds.rb`, `spec/rails_helper.rb`, `config/application.rb`, `.github/workflows/ci.yml`, `.rubocop.yml`, `.ruby-version`, `Dockerfile`, `README.md`); all line references below are to the current working-tree files. No application, schema, spec, or planning files were modified for this review.

## Executive Summary

The core ledger is a clean, small Rails 8 domain skeleton: registry tables, actors, financial recordings, four concrete instruments, and a two-entry double-entry ledger. The happy-path tests cover origination and the simple two-entry model, and the schema largely matches `docs/schema_planning.md` for the tables that exist.

However, the most important invariants are not enforced anywhere:

1. **Exchange state is ephemeral and not persisted.** `produce!`/`consume!` state lives only in an instance variable, so a normal request that reloads a contract cannot consume it; `produce!` can also reset a consumed contract and allow a second sale.
2. **`consume!` mutates a ledger entry in place** (`ledger_entry.update!(party: buyer)`) with no ownership check, locking, buyer validation, or payment/consideration entries, erasing the prior holder and contradicting the proposal's "immutable ledger of facts".
3. **The double-entry invariant is bypassable.** `Recordable` exposes a class method `originate!`, not the documented `after_create` hook. Calling `PromissoryNote.create!` directly (or creating a `FinancialRecording` directly) leaves an unbalanced/orphaned ledger.
4. **Schema constraints are permissive where the domain is strict.** There is no unique constraint on `[instrument_type_id, concrete_id]`, no FK/index on `concrete_id`, no positive-value validation or check constraint, and no unique constraint on `actor_profiles.actor_id`.
5. **Documentation drift is material.** `maturity_registry` is described as part of the registry layer but does not exist; `day_count_conventions` exists but has no model, seed, or usage; the proposal's Scenario 1 says four balancing entries while the implementation always creates two; and the proposal's `after_create`/polymorphic association design differs from the actual manual lookup design.

No **Critical** issue is assigned below: the app currently has no user-facing routes/controllers (`config/routes.rb:1-14`), so the correctness defects are not yet remotely exploitable. They are nevertheless High priority before any UI, import, or API layer is added.

## Prioritized Findings

Severity rubric: **High** = financial correctness or data-integrity defect that will produce wrong ledger facts; **Medium** = robustness/scale/maintainability defect with clear failure modes; **Low** = cleanup or future-facing concern. `Effort`: S/M/L.

| # | Severity | Classification | Finding | Location | Recommendation | Effort |
|---|----------|----------------|---------|----------|----------------|--------|
| 1 | High | Confirmed bug | `produce!`/`consume!` state is an instance variable only; reload/fresh instance cannot consume, and `produce!` can reset a consumed contract for resale | `app/models/concerns/exchangeable.rb:6-17,30` | Persist exchange state (state record or status column), enforce transitions, reload/ownership checks | M |
| 2 | High | Confirmed bug / design | `consume!` overwrites the creditor ledger entry's `party` in place; no lock, no ownership check, no `buyer != creditor`/`buyer != debtor` guard, no price/payment entries, no audit timestamp | `app/models/concerns/exchangeable.rb:14-32`; `db/schema.rb:64-72` | Append transfer/settlement entries or a transfers table; lock recording/entry; validate buyer and consideration; record timestamps | L |
| 3 | High | Confirmed bug | Direct contract creation bypasses `Recordable`; no callback or model/DB invariant guarantees a recording and balancing entries exist | `app/models/concerns/recordable.rb:4-54`; `app/models/bond.rb:1-7` (same for other instruments); `docs/macro_architecture_proposal.md:69` | Enforce creation through `originate!` or add `after_create` ledger generation plus validation/constraints; test bypass attempts | M |
| 4 | High | Confirmed bug | `financial_recordings` has no unique constraint/index on `[instrument_type_id, concrete_id]` and no index on `concrete_id`; duplicate recordings make `find_by` pick an arbitrary row; `concrete_id` has no FK or type/existence check | `db/schema.rb:50-57,85-90`; `app/models/financial_recording.rb:11-19`; `app/models/concerns/exchangeable.rb:36-40` | Add composite unique index, index on `concrete_id`, and validate/resolve concrete existence; define orphan policy | M |
| 5 | High | Confirmed bug | `value_units` (and concrete instrument values) allow zero/negative values; `originate!` does not tie `value_units` to the contract's face/amount/par value, so unbalanced or nonsensical ledger entries are accepted | `app/models/ledger_entry.rb:6`; `db/schema.rb:64-72`; `app/models/concerns/recordable.rb:36-49`; `app/models/bond.rb:5`, `app/models/promissory_note.rb:5`, `app/models/check.rb:5`, `app/models/bank_deposit.rb:5-6` | Validate numericality `> 0`; validate/derive ledger value from concrete value; add DB check if policy permits; test zero, negative, mismatch | M |
| 6 | Medium | Confirmed bug | Migration 2 inserts instrument code 40 only on `dir.up` and has no `dir.down` delete; rollback leaves code 40 behind, and re-running the migration fails on the unique index. Seeds duplicate the same ids with `find_or_create_by!` | `db/migrate/20260626194428_add_bank_deposits_to_ledger.rb:8-13`; `db/migrate/20260626172823_create_macro_economic_ledger.rb:79-90`; `db/seeds.rb:5-18` | Add symmetric `dir.down` delete and/or make migration rows idempotent (`INSERT ... ON CONFLICT DO NOTHING`); keep one source of seed truth | S |
| 7 | Medium | Design / drift risk | Instrument/direction codes are hard-coded in five places (contract mapping, exchangeable mapping, concrete resolver, seeds, migrations) with no shared constant or registry-driven class mapping | `app/models/concerns/recordable.rb:10-21`; `app/models/concerns/exchangeable.rb:25,45-52`; `app/models/financial_recording.rb:12-18`; `app/models/actor.rb:8,15`; `db/seeds.rb:5-18`; `db/migrate/20260626172823_create_macro_economic_ledger.rb:82-88` | Centralize registry codes/class mapping (constants, enum, or registry metadata); look up by id or named scope; assert coverage in specs | M |
| 8 | Medium | Confirmed bug | Deleting a concrete instrument does not delete or invalidate its `FinancialRecording`/`LedgerEntry` rows (`concrete_id` has no FK and contracts have no inverse association); deleting an `Actor` with entries raises an FK error because `has_many :ledger_entries` lacks `dependent` | `db/schema.rb:50-57,85-90`; `app/models/actor.rb:3`; `app/models/bond.rb:1-7` | Define deletion policy explicitly: `dependent: :restrict_with_error` for actors, and a polymorphic inverse association or service-level purge/reversal for concrete instruments | M |
| 9 | Medium | Design / performance | `Actor#property` and `#duties_to_pay` look up the registry by magic code on every call and run separate sums; no composite index on `[party_id, direction_id]`; `FinancialRecording#concrete` is not an association, so it queries per instance and cannot be eager-loaded | `app/models/actor.rb:7-17`; `db/schema.rb:69-71`; `app/models/financial_recording.rb:11-19` | Use cached registry ids/constants or joins; add composite index for balance queries; make concrete a real association or batch resolver; avoid per-call registry queries | M |
| 10 | Medium | Confirmed bug / schema | `has_one :actor_profile` is not enforced by a unique index on `actor_profiles.actor_id`; multiple profiles per actor are possible. Registry models also have no `internal_code` validations (only DB unique/NOT NULL) | `db/schema.rb:19-23`; `app/models/actor.rb:2`; `app/models/actor_profile.rb:1-4`; registry models (`app/models/instrument_registry.rb:1-5`, `app/models/liquidity_class_registry.rb:1-5`, `app/models/account_direction_registry.rb:1-5`) | Add unique index on `actor_profiles.actor_id`; add presence/uniqueness/numericality validations on registry `internal_code` | S |
| 11 | Medium | ~~Test / setup~~ Resolved by T-5000 | *Original finding:* Specs depend on registry rows being present but `spec/rails_helper.rb` never loads seeds/fixtures, so a clean test bootstrap would fail at `find_by!(internal_code: ...)`. *Status:* Fixed in T-5000 — `spec/rails_helper.rb:36-38` now calls `Rails.application.load_seed` after `maintain_test_schema!`, and a clean `RAILS_ENV=test bundle exec rspec` passes 31 examples, 0 failures. Remaining gap: no regression spec asserts the clean-DB/seed invariants | `spec/rails_helper.rb:36-38`; `app/models/actor.rb:8,15`; `spec/models/financial_recording_spec.rb:7-8` | Add a spec asserting a clean test DB has the required registry rows and seed idempotency | S |
| 12 | Medium | Test gap | No spec covers fresh-instance/reloaded `consume!`, double consume, buyer equal to current creditor/debtor, missing recording/entry, invalid registry code, negative/zero values, duplicate recording constraints, orphan deletion, or seed idempotency; only happy paths and presence validations are asserted | `spec/models/bond_spec.rb:59-75` (same pattern in bank_deposit/check/promissory_note specs); `spec/models/ledger_entry_spec.rb:17-37`; `spec/models/actor_spec.rb:10-40` | Add failure/edge-case specs for each invariant and regression test for migration/seed idempotency; add registry/profile specs | M |
| 13 | Medium | Documentation drift | Docs and implementation disagree on registry tables, cross-table deletion, ledger immutability, and the documented polymorphic/enum design (detailed in the table below) | `docs/macro_architecture_proposal.md:38,42-44,50-51,53-59,69-70`; `docs/schema_planning.md:42-48,108-140`; actual `db/schema.rb:44-48,50-57,64-72` | Update docs to the chosen design, or implement the documented design; mark future `maturity_registry`/`day_count_conventions` explicitly as planned/deferred | S |
| 14 | Low | Design / placement | `Actor#display_status` writes formatted output with `puts` from the domain model, and the spec asserts stdout formatting | `app/models/actor.rb:20-28`; `spec/models/actor_spec.rb:42-47` | Move formatting to a presenter/view or return a structured hash; test returned values instead of stdout | S |
| 15 | Low | Design / error handling | `consume!` raises a generic `RuntimeError` when no recording exists but uses `find_by!` (`RecordNotFound`) when the entry is absent; `originate!` raises a generic runtime error for unknown classes; `FinancialRecording#concrete` silently returns `nil` for unknown/missing concrete | `app/models/concerns/exchangeable.rb:20-26,51`; `app/models/concerns/recordable.rb:15`; `app/models/financial_recording.rb:11-18` | Use domain-specific error classes/validation results consistently; fail loudly for invariant violations | S |
| 16 | Low | Unused schema / future | `day_count_conventions` exists in schema/migration and in `docs/schema_planning.md`, but has no model, seed, association, or usage; `maturity_registry` is described in the proposal but absent | `db/schema.rb:44-48`; `db/migrate/20260626172823_create_macro_economic_ledger.rb:73-77`; `docs/schema_planning.md:108-117`; `docs/macro_architecture_proposal.md:43,130` | Decide whether these are planned or out of scope; add model/relations when used or remove/annotate the dead table; align the proposal | S |
| 17 | Low | Infra / scope | Solid Queue/Cache/Cable are configured (separate SQLite databases) but there are no concrete jobs, mailers, caching, or Cable channels; routes expose only the health check | `config/database.yml:26-41`; `Gemfile:29-31`; `config/routes.rb:1-14`; `app/controllers/application_controller.rb:1-3` | Fine for an early-stage ledger-only app; document the intended use and add configuration only when the first job/cache/channel is introduced | S |

### Clarifications on checked-but-not-issues (to avoid overstating)

- `@concrete ||=` and `@financial_recording ||=` do **not** permanently cache `nil` under Ruby semantics: when the RHS evaluates to `nil`, the instance variable remains `nil` and the call re-queries next time. The real concerns are repeated queries, stale non-`nil` memoization after association changes, and silent `find_by` misses (`app/models/financial_recording.rb:11-19`, `app/models/concerns/exchangeable.rb:36-41`).
- `validates :value_units, presence: true` (`app/models/ledger_entry.rb:6`) does not reject `0` because `0.present?` is true in Rails; it also does not reject negatives. The missing check is numericality/positivity, not merely presence.
- The schema deliberately has no CHECK constraints per `docs/schema_planning.md:2`, so missing DB checks are partly a documented policy choice; the findings above recommend at least model validations and, where the team wants DB enforcement, an explicit policy change.

## Confirmed Double-Entry and Business-Logic Issues

### 1. Ephemeral exchange state (`produce!` / `consume!`)

`Exchangeable#produce!` stores `@current_market_price` and `@status = :produced` in instance variables (`app/models/concerns/exchangeable.rb:6-9`). `consume!` checks `@status != :produced` (`app/models/concerns/exchangeable.rb:15-17`) and then sets `@status = :consumed` (`app/models/concerns/exchangeable.rb:30`). None of this is persisted:

- After `reload` or in a new request/process, `@status` is `nil`, so `consume!` always returns `false`.
- Calling `produce!` again on an already consumed object sets `@status = :produced`, allowing a second `consume!` and a second transfer of the same Right of Action.
- `@current_market_price` is assigned but never read; the purchase price/discount is lost, and no ledger entry records consideration.
- Existing specs only call `produce!` and `consume!` on the same in-memory object (`spec/models/bond_spec.rb:65-74` and the equivalent in `bank_deposit_spec.rb`, `check_spec.rb`, `promissory_note_spec.rb`), so they cannot detect that the state is not persisted.

**Recommendation:** Persist lifecycle state (for example the intended state-record pattern, or a `status`/`market_price` pair on the recording/contract plus a transfer record), guard transitions (`produced -> consumed`, never back), reload before mutation, validate the caller/current holder, and add specs using a fresh/reloaded instance.

### 2. `consume!` mutates history and lacks ownership/concurrency checks

`consume!` finds the single Right of Action entry with `find_by!` and executes `ledger_entry.update!(party: buyer)` (`app/models/concerns/exchangeable.rb:25-29`). Consequences:

- The previous holder is erased. There is no record of who held the claim before the transfer or when the transfer occurred; `ledger_entries` has no timestamps at all, and `financial_recordings` only has `created_at` (`db/schema.rb:50-57,64-72`). This conflicts with the proposal's "pure ledger of facts" / "immutable ledger of macroeconomic facts" language (`docs/macro_architecture_proposal.md:38`) and with the statement that `consume!` simply moves the `Right of Action` (`docs/macro_architecture_proposal.md:70`) as a current-state shortcut.
- There is no locking or optimistic-concurrency check. Two concurrent buyers can both read the same entry and both call `update!`, with the last write winning; both may believe they purchased it.
- No check prevents `buyer == current creditor` (a no-op that still returns `true`) or `buyer == debtor` (the debtor ends up holding a Right of Action against themselves while the Duty remains, without any settlement semantics).
- The buyer provides no consideration in the ledger: no cash/asset leg, no price entry, and no clearing/settlement record. The "wealth transfer" only relabels the claim.
- If a recording ever has multiple Right of Action entries (e.g., duplicate entries, which the schema allows), `find_by!` selects one arbitrarily.

**Recommendation:** Decide whether transfers are destructive current-state updates or append-only facts. For an audit-grade ledger, prefer append-only transfer/settlement entries (or a transfers table) and keep `ledger_entries` immutable; at minimum lock the recording/entry in the transaction, validate buyer identity and distinctness from current holder/debtor, persist price/consideration, and add timestamps plus concurrency/idempotency tests.

### 3. Double-entry invariant is bypassable

The proposal says `Recordable` uses `after_create :generate_ledger_entries!` (`docs/macro_architecture_proposal.md:69`). The implementation instead defines a class method `originate!` (`app/models/concerns/recordable.rb:4-54`) and does not install a callback. Therefore:

- `PromissoryNote.create!(...)` (or the same on `Bond`, `Check`, `BankDeposit`) creates a concrete instrument with no `FinancialRecording` and no ledger entries.
- `FinancialRecording.create!(...)` directly accepts any `concrete_id` and creates an empty hub with no entries; `LedgerEntry` creation is likewise unconstrained (can add one entry, duplicate entries, or entries with mismatched values).
- There is no validation or DB constraint that a recording has exactly two balancing lines (one direction-1 and one direction-2), or that the total debit/credit value balances.

This is the main reason a future ingestion task or console use could silently corrupt the ledger even while all specs pass.

**Recommendation:** Make ledger generation unavoidable: either make contract creation through `originate!` the only supported path (e.g., private class creation wrapper + explicit API), or implement the documented `after_create` callback and validate recording/entry invariants. Add model validations and tests that direct `.create!` cannot leave a contract without a balanced recording, and that a recording's entries balance.

### 4. Value invariants and input validation

`LedgerEntry` only validates presence of `value_units` (`app/models/ledger_entry.rb:6`). It allows `0` and negative numbers, and there is no validation that `value_units` is an integer (SQLite is dynamically typed; Rails may cast floats/strings). `originate!` takes `value_units:` separately from the concrete `attributes` (`app/models/concerns/recordable.rb:7,24-49`), so a 500-unit promissory note can be originated with `value_units: 1`, a negative amount, or a value inconsistent with its face value. Concrete validations also only check presence (`app/models/bond.rb:5-6`, `app/models/promissory_note.rb:5-6`, `app/models/check.rb:5-6`, `app/models/bank_deposit.rb:5-6`), allowing zero/negative face values, past maturity dates, or a `due_date` before `issuance_date`.

**Recommendation:** Add `numericality` validations (integer, `greater_than: 0`) to `LedgerEntry#value_units` and all monetary fields; decide and document whether ledger value must equal the concrete face/amount/par value (or derive it from the concrete record); validate date ordering; and add corresponding specs.

## Data Integrity & Schema Findings

### 5. Missing indexes/constraints on `financial_recordings`

`db/schema.rb:50-57` creates:

- `instrument_type_id` and `liquidity_class_id` with indexes and FKs (`db/schema.rb:86-87`).
- `concrete_id` with `null: false` but **no index**, **no FK**, and **no uniqueness constraint**.

Queries in `Exchangeable#financial_recording` use `FinancialRecording.find_by(concrete_id: self.id, instrument_type_id: instrument_type.id)` (`app/models/concerns/exchangeable.rb:39`). Without a unique index the database permits multiple hubs for one contract, and `find_by` silently chooses one. The payload/type relationship is also unenforced: `concrete_id` can point at a nonexistent row, a row of the wrong table, or a row whose class does not match `instrument_type_id`. `FinancialRecording#concrete` returns `nil` for an unknown class/code or missing row (`app/models/financial_recording.rb:11-19`), hiding the corruption.

**Recommendation:** Add a unique index on `[instrument_type_id, concrete_id]`, an index on `concrete_id`, and either a real polymorphic association (`concrete_type` + FK strategy) or explicit existence/type validation. Add a regression spec for duplicate/orphan/mismatched recordings.

### 6. Deletion / referential integrity

Only `actor_profiles.actor_id`, `financial_recordings.instrument_type_id`, `financial_recordings.liquidity_class_id`, `ledger_entries.recording_id`, `ledger_entries.party_id`, and `ledger_entries.direction_id` have foreign keys (`db/schema.rb:85-90`). There is no FK from `financial_recordings.concrete_id` to any concrete instrument table (hard to express across four tables, but the application can still enforce it), and no inverse association from `Bond`/`PromissoryNote`/`Check`/`BankDeposit` to `FinancialRecording`.

Consequences:

- `bond.destroy` leaves `FinancialRecording` and its `LedgerEntry` rows behind as orphans; `Exchangeable#financial_recording` on another record could still find them.
- `actor.destroy` with ledger entries raises a database FK error because `Actor` has `has_many :ledger_entries` without `dependent:` (`app/models/actor.rb:3`). That may be desirable for auditability, but it should be an intentional `restrict_with_error` policy rather than an accidental exception.
- `InstrumentRegistry#has_many :financial_recordings` and the other registry associations have no `dependent: :restrict_with_error`, so deleting a registry row with recordings is left to the FK error.

**Recommendation:** Add `has_one :financial_recording`/inverse logic (or a resolver/service) and decide deletion behavior in one place; use `dependent: :restrict_with_error` on actors/registries where deletion must be blocked; never delete a concrete instrument with an active recording without a compensating ledger event.

### 7. `actor_profiles` uniqueness and registry validations

`Actor` declares `has_one :actor_profile` (`app/models/actor.rb:2`) and `ActorProfile` validates `display_name` (`app/models/actor_profile.rb:4`), but `actor_profiles.actor_id` has a non-unique index only (`db/schema.rb:19-23`). Multiple profiles per actor can be created and `actor.actor_profile` will choose one. Registry tables have unique indexes on `internal_code` (`db/schema.rb:14-17,59-62,74-77`) but no model-level presence/numericality/uniqueness validations, so invalid objects fail at SQL time rather than validation time.

**Recommendation:** Add a unique index on `actor_profiles.actor_id`; add model validations for `internal_code` on all three registry models (and consider freezing/immutable registry rows). Add uniqueness specs.

### 8. Migration and seed lifecycle

- `db/migrate/20260626194428_add_bank_deposits_to_ledger.rb:8-13` only implements `dir.up`, inserting `40` into `instrument_registry`. Rolling back only this migration drops `bank_deposits` but leaves code `40` in `instrument_registry`. Re-running the migration then attempts a duplicate insert and fails on `index_instrument_registry_on_internal_code` (unique). There is no `dir.down` delete.
- `db/migrate/20260626172823_create_macro_economic_ledger.rb:79-90` also inserts registry rows in `dir.up`; its data inserts are not idempotent and are duplicated by `db/seeds.rb:5-18`. `db/schema.rb` contains no seed rows, so `db:schema:load` alone yields empty registry tables.
- `db/seeds.rb` is idempotent through `find_or_create_by!` (good), and T-5000 added `Rails.application.load_seed` to `spec/rails_helper.rb:36-38` after `maintain_test_schema!`, so clean test bootstraps (including the `NoDatabaseError` rescue path and schema reloads) now seed the required registry rows. There is still no spec asserting these clean-DB/seed invariants.

**Recommendation:** Add a symmetric `dir.down { execute "DELETE FROM instrument_registry WHERE internal_code = 40" }` (or use idempotent inserts), choose either migrations or seeds as the source of seed data (seeds are currently the clearer source for fresh environments), and ensure test setup reliably loads the reference rows (helper/fixture or explicit seeds in `rails_helper`). Add a spec/test task verifying `db:prepare`/rollback/re-migrate and seed idempotency.

## Documentation vs Actual Schema / Behavior

| Area | Documented | Actual | Location |
|---|---|---|---|
| Registry layer | Proposal lists `instrument_registry`, `maturity_registry` (1=On Demand, 2=Fixed Date), `account_direction_registry` (`docs/macro_architecture_proposal.md:42-44`), and roadmap says create all three (`docs/macro_architecture_proposal.md:130`) | No `maturity_registry` table, model, migration, seed, or reference. Only `instrument_registry`, `liquidity_class_registry`, `account_direction_registry` exist (`db/schema.rb:14-17,59-62,74-77`) | `app/models/` has no maturity model; `db/schema.rb` no `maturity_registry` |
| Day-count conventions | `docs/schema_planning.md:108-117` defines `Day_Count_Conventions`; migration/schema create `day_count_conventions` (`db/schema.rb:44-48`) | Table exists, but no model, no seed, no association, no usage in code; not mentioned in proposal | `db/schema.rb:44-48`; `db/migrate/20260626172823_create_macro_economic_ledger.rb:73-77` |
| Instrument codes | `docs/schema_planning.md:90-91` seeds only 10=Note, 20=Bond, 30=Check; proposal examples only 10/20 (`docs/macro_architecture_proposal.md:42`) | Code uses 10/20/30 and 40=BankDeposit (`app/models/concerns/recordable.rb:10-16`, `db/seeds.rb:5-8`, second migration `db/migrate/20260626194428_add_bank_deposits_to_ledger.rb:10-11`); `docs/schema_planning.md` is stale for code 40 | `db/seeds.rb:5-8`; `db/migrate/20260626194428_add_bank_deposits_to_ledger.rb:10-11` |
| Balancing entry count | Proposal §3.3 says one recording generates **two** entries (`docs/macro_architecture_proposal.md:50-51`); §3.4 Scenario 1 simultaneously describes **four** entries for a bond (`docs/macro_architecture_proposal.md:55-59`) | `originate!` always creates exactly two entries: one direction-1 creditor entry and one direction-2 debtor entry (`app/models/concerns/recordable.rb:34-49`). No four-entry path exists | `docs/macro_architecture_proposal.md:50-59`; `app/models/concerns/recordable.rb:34-49` |
| Immutable ledger | Proposal calls the database a "pure ledger of facts" / "immutable ledger of macroeconomic facts" and says buying updates `party_id` (`docs/macro_architecture_proposal.md:38,70`) | `consume!` performs `ledger_entry.update!(party: buyer)` (`app/models/concerns/exchangeable.rb:29`), overwriting history; no transfer/audit row; no `updated_at` | `app/models/concerns/exchangeable.rb:25-30`; `db/schema.rb:50-57,64-72` |
| Recordable hook vs method | Proposal says `Recordable` has `after_create :generate_ledger_entries!` (`docs/macro_architecture_proposal.md:69`) | No callback; explicit class method `originate!` (`app/models/concerns/recordable.rb:4-54`) is the only path that creates ledger entries; direct `.create!` bypasses it | `app/models/concerns/recordable.rb:4-54` |
| Financial recording association | `docs/schema_planning.md:121-131` example uses `has_one :financial_recording, as: :concrete` and enums (`instrument_type`, `direction`); fenced as `py` despite being Ruby | Actual models use manual `concrete_id` lookup (`app/models/financial_recording.rb:11-19`, `app/models/concerns/exchangeable.rb:36-41`) and no enums; `LedgerEntry` stores `direction_id` as a plain FK without enum mapping | `docs/schema_planning.md:121-140`; `app/models/financial_recording.rb:11-19`; `app/models/ledger_entry.rb:1-7` |
| Actor property definition | Proposal defines Property as sum of "Cash and Rights of Action" (`docs/macro_architecture_proposal.md:64`) | `Actor#property` sums only `ledger_entries` with direction code 1; there is no Cash ledger/account model or table | `app/models/actor.rb:7-10`; `db/schema.rb:14-90` |
| Model docs / TODO docs | `docs/models/bonds.md` and `docs/models/options.md` are empty files; `docs/To Do/**` contains future design notes (demand, supply, settlement, etc.) | No code/schema implements these yet; no direct contradictions found in the skimmed TODO notes, but they are not linked to any registry/schema constraints | `docs/models/bonds.md` (empty); `docs/models/options.md` (empty); `docs/To Do/**` |

Also noted: `docs/schema_planning.md` line 2 explicitly says CHECK constraints and logic are removed from the DB; the current absence of positivity/balance CHECK constraints is consistent with that document, but the application-side validations needed to interpret the data are also missing (see Findings 4–5). The proposal's `Recordable`/enum example in `docs/schema_planning.md` is stale relative to the implementation.

## Business Logic Placement & Code Quality

- **Presentation in model:** `Actor#display_status` writes directly to stdout with `puts` (`app/models/actor.rb:20-28`), mixing presentation/debug behavior into the domain model; `spec/models/actor_spec.rb:42-47` locks this in with an `output(...).to_stdout` expectation. Move to a presenter or return a value object.
- **Duplicated magic numbers:** Direction codes `1`/`2` and instrument codes `10`/`20`/`30`/`40` are duplicated across `app/models/concerns/recordable.rb:10-21`, `app/models/concerns/exchangeable.rb:25,45-52`, `app/models/financial_recording.rb:12-18`, `app/models/actor.rb:8,15`, `db/seeds.rb:5-18`, and migrations `:82-88`, `:10-11`. A new instrument requires edits in five code locations plus seed/migration and planner docs; a typo silently changes ledger meaning. Centralize this mapping.
- **String-based class dispatch:** `Recordable` uses `case name` with class-name strings (`app/models/concerns/recordable.rb:10-16`); `Exchangeable` uses `case self.class.name` (`app/models/concerns/exchangeable.rb:46-52`). Subclasses or namespaced classes raise "Unknown contract class", and STI/naming refactors break silently. Prefer registry metadata/belongs_to or a class-to-code map.
- **Error handling:** Generic `raise "..."` (`app/models/concerns/exchangeable.rb:22`, `app/models/concerns/recordable.rb:15`) and mixed `find_by!` exceptions (`app/models/concerns/exchangeable.rb:25-26`) make error handling and tests inconsistent; `app/models/financial_recording.rb:11-19` returns `nil` silently on unknown/missing concrete. Use explicit domain errors or validation errors.
- **Performance/N+1:** `Actor#property` and `#duties_to_pay` each issue a registry lookup plus a sum query (`app/models/actor.rb:8-9,15-16`), so rendering a list of actors is at least two extra queries per actor plus registry lookups; `FinancialRecording#concrete` is a query method (`app/models/financial_recording.rb:11-19`) invoked per recording and not eager-loadable. `@concrete`/`@financial_recording` only memoize non-`nil` results and can become stale if the record changes. Add a composite `[party_id, direction_id]` index, avoid per-call registry lookups, and consider a real association/preload or batch lookup.

## Test Coverage Gaps

Existing specs cover:

- Presence validations for each concrete instrument and ledger entry (`spec/models/bond_spec.rb:8-20` (same pattern in the other instrument specs), `spec/models/ledger_entry_spec.rb:17-37`).
- `originate!` happy paths for all four instruments and the two-entry balances (`spec/models/actor_spec.rb:18-40`, each concrete spec's `.originate!` group).
- `FinancialRecording#concrete` happy paths for codes 10/20/30/40 (`spec/models/financial_recording_spec.rb:21-75`).
- `consume!` false before `produce!` and true after, on the same object (`spec/models/bond_spec.rb:59-75`, same pattern in the other instrument specs).
- stdout format for `Actor#display_status` (`spec/models/actor_spec.rb:42-47`).

Missing/weak coverage:

1. **State persistence and reload semantics:** no spec calls `produce!` then reloads/fetches a new instance before `consume!`; no spec covers double-consume or `produce!` after `consume!` (Finding 1).
2. **Ownership/consideration edges:** no spec for `buyer == creditor`, `buyer == debtor`, concurrent consume, multiple Right of Action entries, missing recording, or missing Right of Action entry (Finding 2).
3. **Invariant bypass:** no spec creates a contract via `.create!` or `FinancialRecording.create!` to assert rejection/invariant behavior; no spec checks direct `LedgerEntry.create!` with one entry or mismatched values (Finding 3).
4. **Numeric/date validation:** no spec for `value_units` zero/negative/non-integer, concrete face values zero/negative, `value_units` != face value, `due_date < issuance_date`, or past maturity dates (Findings 4–5).
5. **Schema/uniqueness/orphans:** no spec or migration test for duplicate `[instrument_type_id, concrete_id]`, duplicate actor profiles, missing concrete resolver, or deletion behavior (Findings 4–8).
6. **Registry/seeds:** no specs for registry models or missing registry rows; no seed idempotency test and no regression spec asserting the clean-DB bootstrap now handled by `Rails.application.load_seed` in `spec/rails_helper.rb:36-38` (Findings 8, 11).
7. **Unit coverage gaps:** no `spec/models/actor_profile_spec.rb`, no specs for `AccountDirectionRegistry`, `InstrumentRegistry`, or `LiquidityClassRegistry`, and no `Recordable` unknown-class/invalid-code tests. `day_count_conventions` is entirely untested because it has no model.

## Strengths / Verified Good

Verified during this review:

- **Atomic origination:** `Recordable.originate!` wraps the concrete record, `FinancialRecording`, and both `LedgerEntry` rows in one `ActiveRecord::Base.transaction` (`app/models/concerns/recordable.rb:8-52`), so a validation/DB failure on a later step rolls back the contract and hub too.
- **Correct simple two-entry sides:** for the implemented model, creditor gets direction code 1 (Right of Action) and debtor gets direction code 2 (Duty to Pay), with the same `value_units` (`app/models/concerns/recordable.rb:34-49`); `Actor#property` sums direction 1 and `#duties_to_pay` sums direction 2 without netting them (`app/models/actor.rb:7-17`), matching the proposal's stated separation (`docs/macro_architecture_proposal.md:64`).
- **Reasonable relational foundation:** every required column in `db/schema.rb` has `null: false`; registry codes are unique-indexed; financial recordings reference instrument/liquidity registries with FKs; ledger entries reference recording, party, and direction with FKs and indexes on each (`db/schema.rb:14-90`). The core table shapes match `docs/schema_planning.md:9-84` for the tables that exist.
- **Instrument coverage is symmetric:** all four concrete models include `Recordable` and `Exchangeable` and validate their core presence fields (`app/models/bank_deposit.rb:1-6`, `app/models/bond.rb:1-6`, `app/models/check.rb:1-6`, `app/models/promissory_note.rb:1-6`); `FinancialRecording#concrete` resolves all four happy paths (tested in `spec/models/financial_recording_spec.rb:21-75`).
- **Seed command is idempotent in isolation:** `db/seeds.rb:5-18` uses `find_or_create_by!` for all registry codes, and the current seed codes are consistent with the code's hard-coded mappings (10/20/30/40; liquidity 10/20/30; directions 1/2).
- **No obvious security issue in the current surface:** there are no application routes/controllers beyond the health check (`config/routes.rb:1-14`, `app/controllers/application_controller.rb:1-3`), no raw SQL interpolation in model code (migration `execute` strings are constants), and no mass-assignment sink from request params yet. This will need revisiting when controllers/import endpoints pass user-supplied attributes into `originate!`.
- **Baseline tests pass:** `spec/examples.txt` records 31 passing examples; the existing suite validates the happy-path origination and resolver behavior. (Not re-run during this read-only audit to avoid changing repository state.)

## Suggested Follow-up Order

1. Fix exchange state persistence and `consume!` ownership/concurrency/audit semantics (Findings 1–2).
2. Enforce the double-entry invariant and value/positivity rules at model level (Findings 3–5).
3. Add the missing unique/index/FK-or-validation constraints and deletion policy (Findings 4, 6, 8, 10).
4. Fix migration rollback/idempotency and test bootstrap seeding (Findings 6, 11).
5. Centralize code mappings, move `display_status` out of the model, and add the missing edge-case specs (Findings 7, 9, 12, 14–15).
6. Reconcile `docs/macro_architecture_proposal.md` and `docs/schema_planning.md` with the chosen design (Finding 13; divergence table above).
