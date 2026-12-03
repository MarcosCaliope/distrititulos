# Distrititulos

Sistema de distribuição de títulos para protesto (Cartório/Fortaleza-CE). Aplicação Rails 8
sobre um banco Postgres legado — a mesma base de dados usada há anos por um sistema desktop
em VB6, agora também acessada por esta aplicação web.

## Contexto do banco de dados

O schema é legado, reverso-engenheirado em `db/schema.rb` (não há migrations). As tabelas
principais usam nomes/convenções antigos (`cad_*`, `tbl*`), muitas com chave primária
composta e colunas de largura fixa. Os models Rails mapeiam essas tabelas explicitamente
via `self.table_name`/`self.primary_key` — ver `CLAUDE.md` para detalhes de arquitetura.

O banco também contém um schema separado (`distribuidor`) pertencente a **outra aplicação**
Rails independente que roda no mesmo Postgres — esta aplicação não usa esse schema (exceto
por uma cópia pontual e única de dados de referência, ver `docs/manutencao_dados.md`).

Em desenvolvimento, o app usa a base `distrititulos`, uma cópia da `central` (a base do VB6)
com dados até 27/08/2026 e as colunas e tabelas que este app acrescentou. A `central` continua
em uso pelo VB6 e pelo app `distribuicao` e não tem esses acréscimos, então o app não deve ser
apontado para ela.

## Funcionalidades

### Cadastros (dados de referência)
Apresentantes, Bancos, Devedores, Devedores solidários, Distribuidores, Empresas, Espécies,
Faixas, Protestos, Tipos de documento, Tipos de título, Atos, Feriados, Irregularidades —
CRUD padrão (listar com busca, ver, criar, editar, remover) para cada um. Empresas
(`cad_empresa`) tem uma única linha, com os dados do próprio cartório (endereço, CNPJ,
município) e a configuração SMTP usada no envio da exportação.

### Processos
- **Títulos** — a tabela central do sistema (títulos levados a protesto). Busca por
  protocolo/número, CPF-CNPJ, nome do devedor, data de recebimento/distribuição e valor
  aproximado.
- **Remessas** — histórico de linhas de arquivos de remessa importados. Inclui exclusão em
  massa por ano (com confirmação em duas etapas).
- **Importar remessa** — porta do processo de importação do sistema legado (lê um arquivo de
  remessa de largura fixa enviado por bancos/apresentantes, valida a estrutura e grava
  títulos/devedores/devedores solidários/remessas). Detalhes completos em
  `docs/importacao_remessas.md`.
- **Distribuição de títulos** — porta do processo de sorteio de cartório/distribuidor do
  sistema legado (sorteia entre os títulos recebidos numa data e regrava o protocolo de
  cada um), com uma ação de desfazer. Detalhes completos em `docs/distribuicao_titulos.md`.
- **Exportação de títulos** — porta do processo de exportação do sistema legado (para uma
  data de distribuição, gera um arquivo de remessa de largura fixa por cartório de protesto ×
  apresentante, opcionalmente dividido em vários arquivos, registra cada arquivo em
  `tblarquivos` e envia os arquivos por e-mail aos cartórios). Detalhes completos em
  `docs/exportacao_titulos.md`.

## Rodando localmente

```bash
bin/setup          # instala dependências, prepara o banco, sobe o servidor
bin/rails server    # só subir o servidor
bin/rails test      # testes
bin/rubocop         # lint
```

A conexão de desenvolvimento é via variáveis de ambiente (`CENTRAL_DB_*`), carregadas de um
`.env.development` local (não versionado) via `dotenv-rails`. Ver `CLAUDE.md` para os
detalhes de configuração deste ambiente específico.

### Login e empresas

Toda tela exige login (`/conta/entrar`). Usuários e empresas ficam numa base própria, a de
gestão (`distrititulos_gestao`); os dados de cada empresa ficam na base dela (hoje Fortaleza e
Maracanaú, ver `docs/multiempresa.md`). Na primeira vez:

```bash
bin/rails db:prepare                # cria a base de gestão (a base da empresa já existe)
bin/rails empresas:criar_base SHARD=maracanau   # cria a base de Maracanaú (Fortaleza já existe)
bin/rails gestao:empresas           # cadastra as empresas configuradas
bin/rails gestao:criar_master EMAIL=voce@exemplo.com SENHA=...   # primeiro usuário master
```

O master acessa todas as empresas e telas, cadastra as empresas em "Empresas" e os demais
usuários em "Usuários", marcando a empresa de cada um e as telas que pode abrir.

## Documentação adicional

- `CLAUDE.md` — arquitetura e comandos, voltado para trabalhar no código (humano ou agente).
- `docs/importacao_remessas.md` — layout do arquivo de remessa, regras de validação e o que
  é gravado em cada tabela.
- `docs/validacoes_importacao_remessas.md` — lista completa e ordenada das validações da
  importação de remessa (estruturais e por título) e dos códigos de irregularidade.
- `docs/manutencao_dados.md` — operações de manutenção de dados executadas diretamente no
  banco (fora do controle de versão).
- `docs/devedores_solidarios_no_titulo.md` — gestão de devedores solidários a partir da
  página do título e o rótulo "Dev.Sol." na listagem de títulos.
- `docs/distribuicao_titulos.md` — sorteio de cartório/distribuidor para títulos recebidos,
  a grade de sorteio (`tbldistribuicao`) e o desfazer.
- `docs/integracao_siac.md` — análise das bases Access do SIAC Distribuição
  (`distrititulos.mdb` e as de outras empresas) para importá-las neste app: mapeamento de
  tabelas, problemas nos dados e plano de carga.
- `docs/importacao_tabelas.md` — importação de tabelas da `central` e dos `.mdb` do SIAC.
- `docs/confirmacao_remessas.md` — arquivo de confirmação das remessas importadas.
- `docs/conversao_siac.md` — conversão do staging do SIAC para as tabelas do app, por empresa.
- `docs/multiempresa.md` — uma base por empresa, login por empresa e como acrescentar uma
  empresa.
- `docs/exportacao_titulos.md` — geração dos arquivos de exportação por cartório ×
  apresentante, registro em `tblarquivos` e envio por e-mail aos cartórios.

## Notas de performance

Algumas tabelas são grandes (`cad_titulos` ~5,7M linhas, `tblremessas` ~2,45M linhas) e o
banco usa uma collation que impede o uso de índice em buscas `LIKE`/`ILIKE` por trecho —
por isso a busca nessas telas é limitada a igualdade exata ou faixas em colunas indexadas,
com um `statement_timeout` de segurança onde ainda resta risco (nome do devedor em Títulos).
Antes de adicionar um novo filtro de busca numa tabela grande, vale testar o plano de
execução (`EXPLAIN ANALYZE`) antes de assumir que vai ser rápido.
