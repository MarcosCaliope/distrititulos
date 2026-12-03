# Várias empresas: uma base por empresa

O app atende mais de um cartório. Cada empresa tem a sua própria base Postgres, com o mesmo
schema (`db/schema.rb`); usuários e empresas ficam numa base à parte, a de gestão. Decisão de
02/12/2026: opção A de `docs/integracao_siac.md`, "Separação por empresa".

| Base | Desenvolvimento | Conteúdo |
| --- | --- | --- |
| Gestão | `distrititulos_gestao` | Usuários (`Usuario`) e empresas (`Gestao::Empresa`), com migrations em `db/gestao_migrate` |
| Fortaleza | `distrititulos` (`CENTRAL_DB_NAME`) | A cópia da `central`, base padrão (shard `fortaleza`) |
| Maracanaú | `distrititulos_maracanau` (`MARACANAU_DB_NAME`) | Cartório Albuquerque; recebe os dados do `distrititulos.mdb` do SIAC (shard `maracanau`) |

## Como a empresa é escolhida

- Cada empresa de `Gestao::Empresa` aponta para um shard de `ApplicationRecord::SHARDS`, que
  aponta para uma configuração de `config/database.yml`.
- O usuário logado trabalha na sua empresa. O master, e quem tem "todas as empresas", escolhe no
  topo da tela; sem escolha, abre em Fortaleza.
- Cada requisição roda inteira na base da empresa (`ApplicationController#na_empresa`). Os jobs
  e os e-mails da exportação levam a empresa junto e rodam na base dela (`EmpresaDoJob`).
- O cadastro de empresas (`/gestao/empresas`, só o master) define nome, shard, se está ativa e
  o arquivo `.mdb` do SIAC dela. Usuários de uma empresa desativada não entram.

## Importações por empresa

- **Central:** só para Fortaleza, a única base que é cópia dela (`ImportadorCentral.disponivel?`).
  A opção some do formulário nas outras empresas e o serviço recusa rodar em outra base.
- **SIAC (`.mdb`):** para qualquer empresa. O formulário vem com o arquivo cadastrado na empresa,
  e o staging `siac.*` é criado na base dela. A conversão do staging para as tabelas do app
  (protocolos, apresentantes, títulos) é a próxima etapa, descrita em `docs/integracao_siac.md`.

## Acrescentar uma empresa

1. Em `config/database.yml`, uma configuração nova em cada ambiente, como a `maracanau`:
   em desenvolvimento com `schema_dump: false`, `encoding: WIN1252` e `template: template0`; em
   teste e produção com `schema_dump: schema.rb`.
2. Uma entrada em `ApplicationRecord::SHARDS`.
3. No CI, uma variável `<NOME>_DATABASE_URL` como a `MARACANAU_DATABASE_URL`.
4. Criar a base: `bin/rails empresas:criar_base SHARD=<nome>`. Cria a base, carrega
   `db/schema.rb` e copia de Fortaleza os cadastros de referência que o SIAC não tem
   (`cad_tipodoc`, `cad_especies`, `cad_tipostit`, `irregularidades`, `tblferiados`, `tblatos`,
   `cad_faixas`). Recusa Fortaleza e qualquer base que já tenha as tabelas do app, porque o
   schema recria as tabelas. Em produção, o `db:prepare` do deploy já cria a base e carrega o
   schema; depois disso, rode `bin/rails empresas:copiar_referencias SHARD=<nome>`.
5. Cadastrar a empresa em `/gestao/empresas` (ou `bin/rails gestao:empresas`).

Não use `db:schema:load` ou `db:prepare` nas bases legadas em desenvolvimento: elas têm
`schema_dump: false` justamente para que nada regrave o `db/schema.rb` a partir delas.

## Cuidados

- Use sempre `ApplicationRecord.transaction` e `ApplicationRecord.connection`.
  `ActiveRecord::Base` fica na base de Fortaleza seja qual for a empresa.
- Os feriados copiados para uma empresa nova são os de Fortaleza; os municipais precisam ser
  revistos.
- A `cad_empresa` de uma base nova começa vazia. Ela vem do `tblEmpresa` do SIAC na conversão;
  até lá, telas que leem `cad_empresa` (exportação, regra do `cod_apr`) não funcionam nessa empresa.
- O servidor de desenvolvimento é Postgres 9.4: sem `ON CONFLICT` (`insert_all`/`upsert_all`) e
  sem `CREATE SEQUENCE IF NOT EXISTS`. Por isso o `db/schema.rb` cria as sequences avulsas num
  bloco `DO`.
