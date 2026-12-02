# Importação de tabelas (central e SIAC)

Tela `/importacao_tabelas/new` (menu "Importar tabelas"): escolhe a base de origem e uma tabela
dela, e importa para a base da empresa em que o usuário está trabalhando (ver
`docs/multiempresa.md`), em segundo plano (`ImportacaoTabelaJob`), com progresso ao
vivo na página seguinte (`ImportacaoTabelaProgress`, mesmo esquema da importação de remessa).

| Origem | O que faz | Serviço |
| --- | --- | --- |
| Base central (Postgres do VB6), só para Fortaleza | Insere só os registros que faltam aqui, pela chave primária. Nada existente é alterado; pode ser repetida | `ImportadorCentral` |
| SIAC Distribuição (`.mdb`) | Copia a tabela como está para o schema de staging `siac`, sem converter para as tabelas do app | `ImportadorMdb` + `LeitorMdb` |

## Da central

A base de Fortaleza (`distrititulos`) é uma cópia da `central` que parou em 27/08/2026, e o VB6
continua gravando na `central`. Esta importação traz o que entrou lá depois. Só existe para
Fortaleza: nas outras empresas a opção some e `ImportadorCentral` recusa rodar.

- **Conexão:** `CentralLegadoRecord`, no mesmo servidor e usuário da conexão principal, base
  `CENTRAL_LEGADO_DB_NAME` (padrão `central`). Host, porta, usuário e senha podem ser trocados
  por `CENTRAL_LEGADO_DB_HOST`/`_PORT`/`_USER`/`_PASSWORD`. A sessão abre com
  `default_transaction_read_only`, então nada é gravado na central.
- **Tabelas:** as que existem nas duas bases e têm chave primária. As sem chave
  (`cad_eventual`, `cax_config`, `cfg_bancos`, `eca_totaldia`, `ein_totaldia`, `smt_registro2`,
  `tes_totaldia`) ficam fora, porque não há como saber o que já existe.
- **Como:** percorre a central pela chave primária em lotes de 5.000 (paginação por chave), vê
  quais chaves do lote já existem aqui e copia só as que faltam. Copia só as colunas que existem
  nas duas bases: as acrescentadas pelo app (ex.: `cad_apresenta.scodcompensacao`) ficam com o
  default/NULL e precisam ser preenchidas depois.
- **Sequences:** ao final, avança as sequences da tabela (default de coluna, mais `seq_protocolo`
  para `cad_titulos`) até o valor da central, para que o app não gere números já usados lá.
- **Cuidado:** um registro que existe nas duas bases com a mesma chave é mantido como está aqui,
  mesmo que seja outro registro. Depois da cópia, o app e o VB6 geraram protocolos a partir de
  cópias diferentes de `seq_protocolo`; um título do VB6 com protocolo que o app também usou
  não entra.

Medido em 02/12/2026, com rollback: `tblferiados` traria 12 de 70 registros e `cad_apresenta`
470 de 6.246, em menos de 1 s cada.

## Do SIAC (.mdb)

Primeiro passo da integração descrita em `docs/integracao_siac.md`: copiar as tabelas como estão
para conferir os dados antes de converter.

- **Leitura:** `mdbtools` (`mdb-tables`, `mdb-count`, `mdb-export`), instalado no Dockerfile; no
  WSL, `sudo apt install mdbtools`. Só lê e não cria o `.ldb`, então não disputa trava com o VB6,
  mas uma leitura durante uma gravação do VB6 pode pegar dados pela metade.
- **Arquivo:** caminho no servidor, dentro de `SIAC_DADOS_DIR` (padrão `/mnt/d/SIAC`), com
  extensão `.mdb`. O campo vem preenchido com o arquivo cadastrado na empresa
  (`/gestao/empresas`), ou com `SIAC_MDB_PADRAO` se ela não tiver um.
- **Empresa:** o staging é criado na base da empresa em que o usuário está, então os dados de
  Maracanaú vão para `distrititulos_maracanau`.
- **Destino:** `siac.<tabela em minúsculas>` (ex.: `tblTitulos` → `siac.tbltitulos`). O schema e
  as tabelas são criados pela própria importação, fora do `db/schema.rb`. Todas as colunas são
  texto, mais `arquivo_origem` e `importado_em`. Datas saem como `AAAA-MM-DD HH:MM:SS`.
- **Várias bases:** as quatro bases do SIAC têm o mesmo schema, então a mesma tabela de staging
  recebe todas. Importar de novo um arquivo substitui só as linhas dele (`arquivo_origem`).
  Colunas que uma base tem e outra não são acrescentadas na hora.
- **Encoding:** a base está em WIN1252. Caracteres sem equivalente viram `?`, e NUL é removido,
  para não derrubar o `COPY`.
