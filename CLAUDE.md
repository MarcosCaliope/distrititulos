# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

**Distrititulos**, a Rails 8 admin app for a cartório (Brazilian notary office, Fortaleza-CE)
that manages títulos (bonds/notes) taken to protest. It runs on a legacy PostgreSQL database
that has been in production for years under a desktop VB6 system, and is now also read/written
by this web app. The schema (`db/schema.rb`) was reverse-engineered from that legacy database
— it was NOT built up through Rails migrations, and there is no `db/migrate` directory. Table
and column names are old and in Portuguese (`cad_titulos`, `cad_protesto`, `tblremessas`,
`tbldevedorsolidario`, etc.), many with fixed-width columns and composite primary keys.

Cadastros (reference data) with standard CRUD (index w/ search, show, new/edit, destroy):
Apresentantes, Bancos, Devedores, Devedores solidários, Distribuidores, Empresas, Espécies,
Faixas, Protestos, Tipos de documento, Tipos de título, Atos, Feriados, Irregularidades.
`cad_empresa` (`Empresa` model) is a single-row table describing the cartório itself
(address, CNPJ, município) — the remessa importer reads its `scodmunicipio` to decide how
`cad_titulos.cod_apr` is set (see "Remessa import" below).

Processos (the actual business workflow):
- **Títulos** (`cad_titulos`, ~5.7M rows) — the central table, títulos taken to protest.
- **Remessas** (`tblremessas`, ~2.45M rows) — history of every line from imported remessa files.
- **Importar remessa** — ports the legacy VB6 import (`frmImpTitulos.frm`): parses a
  fixed-width remessa file sent by a bank/apresentante, validates it, and writes
  títulos/devedores/devedor_solidarios/remessas. See "Remessa import" below and
  `docs/importacao_remessas.md`.
- **Distribuição de títulos** — ports the legacy VB6 random cartório/distribuidor draw
  (`frmDistribuicaoNew.frm`): for títulos received on a date, draws a cartório/distribuidor
  via a round-robin grid (`tbldistribuicao`) balanced by faixa de valor, and rewrites the
  título's `protocolo`. See `docs/distribuicao_titulos.md`.
- **Exportação de títulos** — ports the legacy VB6 export (`frmExportaTitulos.frm`): for a
  distribution date, generates one fixed-width remessa export file per cartório de protesto ×
  apresentante (largely re-slicing each título's original `tblremessas.sregistro` line into a
  new layout), optionally split into several files by `cad_empresa.iquantidadetitporremessa`,
  registers each file in `tblarquivos`, and e-mails them to the cartórios (`ExportacaoMailer`,
  SMTP settings read from `cad_empresa` — `ssmtphost`/`ssmtpusuario`/`ssmtpsenha`/etc.,
  `ssmtpsenha` encrypted at rest via Active Record Encryption, keys in Rails credentials under
  `active_record_encryption`, generated with `bin/rails db:encryption:init` — not from static
  Rails config). E-mails are sent with `deliver_later` (see "Background jobs" below).
  See `docs/exportacao_titulos.md`. Outside Fortaleza (`cad_empresa.scodmunicipio` <> `2304400`)
  the file follows the layout the SIAC generates instead (portador `000` for 4+-digit codes,
  raw protocolo, SIAC file name, digitized títulos included), verified byte-for-byte against a
  real SIAC export; see "Layout do SIAC" in that doc.
- **Importar tabelas** (`/importacao_tabelas`) — imports one table chosen from either legacy
  base: from `central` (read-only `CentralLegadoRecord`; Fortaleza only, `ImportadorCentral.disponivel?`),
  only rows missing here by primary key, then advances the table's sequences; from a SIAC `.mdb`
  (default path from the empresa's `arquivo_mdb`, staging in that empresa's database) (via `mdbtools`, path restricted to
  `SIAC_DADOS_DIR`), a raw copy into staging tables in a `siac` schema that the import creates
  itself, outside `db/schema.rb`. Runs as `ImportacaoTabelaJob`. See `docs/importacao_tabelas.md`.
- **Conversão do SIAC** (`bin/rails siac:converter SHARD=...`, `ConversaoSiac`) — converts an empresa's
  `siac.*` staging into the app tables of that empresa's database (never Fortaleza), in one
  transaction, with a report (truncations, orphans, duplicates, per-year count/sum check).
  `REFAZER=sim` deletes the previous conversion first. Rules in `docs/conversao_siac.md`.

When adding a model for one of the still-unmapped legacy tables, follow the pattern in
`app/models/*.rb`: set `self.table_name` and `self.primary_key` explicitly. Composite primary
keys are common (e.g. `Devedor`'s `["tipo_doc", "cpf_cgc"]`, `Remessa`'s
`["codapr", "snomearquivotexto", "isql"]`) — this uses Rails 8's native composite primary key
support, which gives the model a `param_delimiter` class method. Controllers for these models
join the key with it to build/parse the `:id` param (see `DevedoresController#set_devedor`,
`RemessasController#set_remessa`); routes for them need `constraints: { id: /.+/ }` since the
joined key contains the delimiter (see the `:remessas` route).

## Commands

```bash
bin/setup                          # install deps, prepare db, start server
bin/rails server                   # run the app
bin/rails console
bin/jobs                           # standalone Solid Queue worker (production only, and unused there today; see "Background jobs")

bin/rails test                     # run unit/integration tests
bin/rails test:system              # run system tests (Capybara + headless Chrome)
bin/rails test test/models/foo_test.rb        # single file
bin/rails test test/models/foo_test.rb:12     # single test at line

bin/rubocop                        # lint (rubocop-rails-omakase style)
bin/rubocop -a                     # autocorrect
bin/brakeman                       # static security analysis
bin/importmap audit                # audit JS dependencies pulled via importmap

bin/rails db:migrate:gestao        # migrate ONLY the gestão database (never plain db:migrate, see "Database")
bin/rails gestao:empresas          # register in gestão every shard of ApplicationRecord::SHARDS not there yet
bin/rails gestao:criar_master EMAIL=... SENHA=... [NOME=...]   # create or promote a master user
bin/rails empresas:criar_base SHARD=maracanau        # create a new empresa's database from db/schema.rb + reference data
bin/rails empresas:copiar_referencias SHARD=maracanau  # copy Fortaleza's reference cadastros into empty tables
bin/rails siac:converter SHARD=maracanau [REFAZER=sim]  # convert the empresa's SIAC staging into the app tables
```

CI (`.github/workflows/ci.yml`) runs `brakeman`, `importmap audit`, `rubocop`, and
`bin/rails db:test:prepare test test:system` against a real Postgres service — no mocking of
the database layer; it sets `GESTAO_DATABASE_URL` too, for the gestão test database. Tests
cover login/permissions (`test/controllers/acesso_test.rb`, `test/models/usuario_test.rb`), jobs
carrying the empresa (`test/jobs/empresa_do_job_test.rb`) and the table import
(`test/services/`, `test/controllers/importacao_tabelas_controller_test.rb`); the legacy
cadastros and processos have no tests yet. Only gestão has fixtures (`test/fixtures/usuarios.yml`,
`test/fixtures/gestao/empresas.yml`, all passwords `senha123`); integration tests
`sign_in usuarios(:master)` (Devise helpers are included in `test_helper.rb`).

## Background jobs, cache and cable (differ per environment)

Remessa imports (`RemessaImportJob`), table imports (`ImportacaoTabelaJob`) and exportação
e-mails (`deliver_later`) run through Active Job, and import progress lives in `Rails.cache` and
is broadcast over Action Cable. Every job runs in the empresa's database it was enqueued from:
`ApplicationJob` and `EmpresaMailDeliveryJob` (the mailers' `delivery_job`) include
`EmpresaDoJob`, which stores `ApplicationRecord.current_shard` with the job's arguments and
wraps `perform` in `ApplicationRecord.connected_to(shard:)`.
The backends differ by environment:
- **development**: no `queue_adapter` is set, so Active Job uses the in-process `:async`
  adapter. The cache is `:memory_store` and cable is `async`. Everything runs inside the
  `bin/rails server` process, so you don't need `bin/jobs`. This only works because all three
  backends share that one process: a job run from `bin/rails console` or `bin/jobs` would
  write progress to a different process's memory cache and cable, and the browser would never
  see it.
- **test**: `:null_store` cache and the `test` cable adapter.
- **production**: Solid Queue, Solid Cache and Solid Cable, each in its own database
  (`distrititulos_production_{queue,cache,cable}`, schemas in `db/*_schema.rb`).
  `config/deploy.yml` sets `SOLID_QUEUE_IN_PUMA=true`, so the worker runs inside Puma and
  there is no separate job server.

## Database

- **Two kinds of database**, see `config/database.yml`:
  - One database per empresa, all with the schema in `db/schema.rb` and no migrations:
    `primary` (Fortaleza, `distrititulos`) and `maracanau` (`distrititulos_maracanau`). Each is a
    shard of `ApplicationRecord` (`ApplicationRecord::SHARDS`; the first, `fortaleza`, is the
    default shard used by console/rake/tests), and each request runs inside the logged-in
    empresa's shard. In development they have `schema_dump: false`, so `db:migrate`/`db:prepare`
    can never overwrite `db/schema.rb` from a legacy database; a new empresa's database is
    created with `bin/rails empresas:criar_base` (`BaseEmpresa`). See `docs/multiempresa.md`.
  - `gestao` (`distrititulos_gestao`): users and empresas, owned by Rails, migrations in
    `db/gestao_migrate`, schema in `db/gestao_schema.rb`. Models inherit `GestaoRecord`. Run
    `bin/rails db:migrate:gestao`.
- **Always `ApplicationRecord.transaction`/`.connection`, never `ActiveRecord::Base`'s**:
  `ActiveRecord::Base` stays on `primary` regardless of shard, so a transaction opened on it
  would not cover what the models write, and raw SQL would hit the wrong empresa.
- PostgreSQL only. The schema lives entirely in `db/schema.rb` (loaded via
  `db:schema:load` / `db:test:prepare`), not built from migrations.
- The schema declares a Postgres schema/namespace `distribuidor`
  (`create_schema "distribuidor"`) that belongs to a **separate, independent Rails app**
  sharing the same Postgres instance — this app does not use it, except for one deliberate
  one-time copy of reference data (`irregularidades`, see `docs/manutencao_dados.md`). Also
  present: several standalone sequences used as column defaults for legacy tables (e.g.
  `cax_lanc_id`, `smt_devedor_id_dev`, `seq_protocolo`) that aren't tied to Rails-style
  serial/identity columns — preserve them if you regenerate the schema dump. They (plus
  `seq_protocolo`) are created in a `DO` block, because the legacy server is Postgres 9.4, which
  has no `CREATE SEQUENCE IF NOT EXISTS` (and no `ON CONFLICT`, so no `insert_all`/`upsert_all`;
  use `insert_all!`).
- Development database connection is fully env-driven (`CENTRAL_DB_NAME`, `CENTRAL_DB_HOST`,
  `CENTRAL_DB_PORT`, `CENTRAL_DB_USER`, `CENTRAL_DB_PASSWORD`), loaded from a local
  `.env.development` (not versioned, via `dotenv-rails`), with `CENTRAL_DB_NAME` defaulting to
  `distrititulos` — there's no hardcoded local dev database name (`config/database.yml`).
- The `distrititulos` database is a **copy** of the legacy `central` database (its data stops
  at 27/08/2026), since extended by this app: `cad_apresenta.scodcompensacao` and other
  columns, the `irregularidades` table, the `distribuidor` schema. `central` still exists on
  the same server, is still written by the VB6 system and used by the `distribuicao` app, and
  lacks those additions — never point this app at it (`CENTRAL_DB_NAME=central`): importação
  and exportação would break, and writes would land in live legacy data. Títulos the VB6
  recorded in `central` after the copy are not in `distrititulos`.
- Test database names are fixed: `distrititulos_test`, `distrititulos_maracanau_test` and
  `distrititulos_gestao_test`.
- Data-only maintenance done directly on the database (not expressible as a versioned
  migration, since there are none) is logged in `docs/manutencao_dados.md` — check it before
  assuming a column's historical values are consistent.

## Login, empresas and permissions

Ported from the `agetur` app (`../agetur`), adapted to one database per empresa:
- Devise `Usuario` (gestão database; `database_authenticatable`, `rememberable`, `validatable`;
  not registerable or recoverable). Login at `/conta/entrar`. Every controller requires a
  signed-in user except Devise's own; the nav only renders when signed in.
- `Gestao::Empresa` (table `empresas` in gestão: `nome`, `shard`, `ativa`) is one cartório and
  points to its shard. Not to be confused with `::Empresa`, the single `cad_empresa` row inside
  each empresa's own database.
- `ApplicationController#definir_empresa` sets `Current.usuario`/`Current.empresa`: a `master`
  or `todas_empresas` user works in the empresa picked in the header (`session[:empresa_id]`,
  `TrocaEmpresaController`), anyone else only in their `empresa_id`. `na_empresa`
  (`around_action`) runs the action in that empresa's shard; without an empresa, only the home
  page and the free screens open (`exigir_empresa!`).
- Route permissions: `Usuario#permissoes` (array of `"controller#action"`, `new`/`edit` share
  `create`/`update`'s key) or `acesso_total`; `master` passes everything. `Permissao` builds the
  list from the routes, labels in `config/locales/permissoes.pt-BR.yml` (add one for a new
  screen). `Permissao::LIVRES` skip the check (home, Devise, troca de empresa, minha senha);
  `Permissao::SO_MASTER` (the `usuarios` and `gestao/empresas` cadastros) is master-only even
  with `acesso_total`. A master with no empresa chosen works in Fortaleza (the default shard).
  `ApplicationHelper#link_to` drops links to routes the user can't open, so views need no
  per-link checks.
- I18n: `config.i18n.default_locale` is `pt-BR` only so Devise/validation messages come in
  Portuguese (`devise-i18n`, `rails-i18n`); the app's own screens keep hardcoded strings.

## Architecture notes

- Standard Rails MVC, no API layer, no JS framework — server-rendered ERB views with
  Hotwire (Turbo/Stimulus) and Bootstrap 5 (loaded via CDN `<link>`/`<script>` tags in
  `app/views/layouts/application.html.erb`, not through the asset pipeline/importmap).
- Controllers follow a consistent CRUD shape (`index`/`show`/`new`/`create`/`edit`/`update`/
  `destroy`), one per cadastro/processo table.
- The app's own screens use no translation keys (I18n is set up only for Devise and validation
  messages, see above) — labels/messages are hardcoded Portuguese strings directly in the
  views/controllers, not translation keys. **Dates/datetimes displayed as read-only text**
  (index/show pages, alerts) go through `formatar_data`/`formatar_data_hora`
  (`app/helpers/application_helper.rb`) to render `dd/mm/aaaa`, since Ruby's default
  `Date`/`Time#to_s` is ISO. Don't apply this to `date_field`/`date_field_tag` values (HTML5
  requires ISO) or to anything feeding routing/`to_param` — `Feriado` uses `dtferiado` (a
  `Date`) as its primary key, so its ISO string is still what appears in URLs even though the
  link text is formatted.
- **Search pattern depends on table size**, because the Postgres collation in use prevents
  index usage on `LIKE`/`ILIKE`, even prefix-only:
  - Small cadastro tables (`apresentantes`, `bancos`, `devedores`, ...): `index` does an
    `ILIKE` match against name/code columns via `?q=`, capped at `limit(50)`.
  - Large tables (`cad_titulos` ~5.7M rows, `tblremessas` ~2.45M rows,
    `titulos_controller.rb`/`remessas_controller.rb`): filters are restricted to exact-match
    equality on indexed columns (protocolo, num_tit, cpf_cgc, codapr, dates, ...), since any
    filter on a non-indexed column can force a near-full-table scan. `devedor` (name) on
    Títulos is the one exception that still needs substring search, so it's wrapped in a
    `SET LOCAL statement_timeout` inside a transaction to turn a runaway query into a friendly
    error instead of a hang. **Before adding a new filter to a large table**, check
    `EXPLAIN ANALYZE` rather than assuming it'll be fast — see the comments in
    `titulos_controller.rb`/`remessas_controller.rb` for the full reasoning. The same
    degrade-gracefully-on-timeout idea shows up again in
    `TitulosController#protocolos_com_devedor_solidario` (the "Dev.Sol." label on the títulos
    listing): a `WHERE protocolo IN (...)` against `tbldevedorsolidario` can't use its only
    index selectively, so that lookup runs with its own `SET LOCAL statement_timeout` in a
    separate transaction and just omits the label if it times out — see
    `docs/devedores_solidarios_no_titulo.md`.
- **Bulk destructive operations require typed confirmation**: `RemessasController#purge`
  (delete all remessas from a year and earlier), `RemessaImportsController#cancel` (undo an
  entire remessa import), and `DistribuicoesController#desfazer` (undo a day's distribuição,
  via `DesfazerDistribuicao`) all do a `GET` that previews the affected row count, then only
  execute on `DELETE` if the user retypes the year/filename/date as confirmation. Follow this
  two-step pattern for any other bulk/irreversible delete.
- **Remessa import** (`app/services/remessa_importer.rb`) is a plain service object (not a
  model) that ports `frmImpTitulos.frm` from the legacy VB6 system: parses a 600-column
  fixed-width file, runs structural validations that abort the whole import (nothing is
  written) if they fail, then per-título validations ("críticas") that don't abort — they just
  mark that título irregular (`tipo_tit = "*"`, `icodirregularidade` set) and keep going, same
  as the original. One exception: an unknown espécie (position 214) doesn't mark the título
  irregular; it is created in `cad_tipostit` with the next numeric code
  (`RemessaImporter#criar_tipo_tit`). Everything is wrapped in one `ApplicationRecord.transaction` (a deliberate
  change from the original, which wrote row-by-row with no transaction). Full field layout and
  what gets written is documented in `docs/importacao_remessas.md`; the complete, ordered list
  of validations (structural and per-título) and irregularidade codes is in
  `docs/validacoes_importacao_remessas.md` — read both before touching this service, since the
  fixed-width offsets and validation order both need to stay byte-for-byte compatible with the
  legacy format. Two lookups worth knowing before changing them: the header's apresentante is
  resolved by `cad_apresenta.scodcompensacao` (not via `cad_bancos`); outside Fortaleza it
  follows the SIAC's rules instead (CENPROT `TAB` remessas by name, unknown apresentantes
  registered on the fly; see the end of `docs/validacoes_importacao_remessas.md`), and the `cod_apr` written
  to every título depends on whether `cad_empresa.scodmunicipio` is Fortaleza-CE's IBGE code
  (`2304400`) or not, computed once per file from the header's apresentante.
  `RemessaImportsController#create` doesn't call the importer inline: it generates a UUID
  (`RemessaImportProgress.build_id`), enqueues `RemessaImportJob.perform_later(id, filename,
  content)` (Active Job), and redirects immediately to `show`, so uploading a
  large file doesn't block the request. The job passes an `on_progress:` callback into
  `RemessaImporter`, which `RemessaImportProgress` (`app/services/remessa_import_progress.rb`)
  uses to persist state in `Rails.cache` (survives a page reload) and broadcast live updates
  over Turbo Streams (Action Cable) to the open `show` page.
