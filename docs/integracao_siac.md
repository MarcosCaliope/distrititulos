# Integração da base SIAC Distribuição

Análise das bases Access do sistema legado VB6 **SIAC Distribuição de Títulos**
(`D:\SIAC\Distribuicao`) para importar seus dados neste app. Feita em 18/11/2026, em modo
somente leitura (Jet OLEDB `Mode=Read`), sobre as bases como estavam nessa data.

## Resumo

A integração é viável com um único importador, mas exige antes tornar o distrititulos
**multiempresa**: hoje ele só conhece a Central de Fortaleza, e os dados do SIAC vêm de 4
empresas de outros municípios, cada uma em sua própria base Access.

O sistema legado é o **SIAC Distribuição de Títulos** (VB6 + Access/Jet 4.0). O executável
escolhe a base pelo arquivo `Distribuicao de Titulos.ini` (`DBName=`), e cada cartório tem a sua:

| Empresa (tblEmpresa) | Município (IBGE) | Base | Títulos | Período | Apresentantes | Devedores |
| --- | --- | --- | --- | --- | --- | --- |
| Cartório Albuquerque | Maracanaú (2307650) | `D:\SIAC\Distribuicao\Dados\distrititulos.mdb` | 440.069 | 02/1998 – 08/2026 | 2.834 | 50.975 |
| Amélia de Sousa Frota | Itapipoca (2306405) | `D:\SIAC\SIAC-Protesto\DadosAmelia\DistriTitulos.mdb` | 67.410 | 10/1998 – 05/2026 | 657 | 15.055 |
| Cartório Alencar Furtado 1º Ofício | Pacatuba (2309706) | `D:\SIAC\SIAC-Protesto\dadosAFurtado\DistriTitulos.mdb` | 32.783 | 02/2010 – 10/2026 | 454 | 9.512 |
| Cartório Cláudio Pinho 1º Ofício | São Gonçalo do Amarante (2312403) | `D:\SIAC\SIAC-Protesto\dadosCpinho\DistriTitulos.mdb` | 30.715 | 03/2010 – 09/2026 | 487 | 7.826 |

As quatro bases têm o mesmo schema (diferenças só de ordem e tamanho de colunas e 3 campos
opcionais). Por isso "a empresa de cada banco" pode vir da própria base: cada `.mdb` tem uma
única linha em `tblEmpresa` que a identifica, com o código IBGE do município.

Principais conclusões:

- **Faltam conceitos no destino.** O distrititulos não tem empresa nos títulos, apresentantes
  ou distribuição, e seus cartórios (`cad_protesto`, `cad_distribuidor`) são os de Fortaleza.
  Os de Maracanaú, Itapipoca etc. não existem.
- **Protocolos colidem entre as bases.** Cada base numera `tblTitulos.iCodigo` a partir de 1.
  No destino, o `protocolo` (chave de `cad_titulos`) é numérico de 10 dígitos ou
  `I00001`…`I12393`. Os protocolos do SIAC precisam de um prefixo por empresa.
- **Os dados têm órfãos.** Só na base de Maracanaú, 52.671 títulos apontam para apresentantes
  inexistentes e 2.047 para devedores inexistentes. Felizmente o título guarda cópia do nome e
  do documento.
- **O SIAC guarda mais do que o destino comporta.** Situação (pago, cancelado, devolvido,
  sustado), baixa, selos, livro/folha e custas não têm coluna em `cad_titulos`.

## Base legada

Cada base SIAC é um `.mdb` Access 2000 (Jet 4.0) com 22 tabelas. Só 10 delas têm dado de
negócio; as demais são do framework de telas do VB6. O sistema também tem um modo SQL Server
(`DBServer=1`, `Dsource=ntmarcos\sqlexpress`), que não está em uso: hoje `DBServer=0`.

Volumes na base de Maracanaú:

| Tabela | Linhas | Conteúdo | Importar? |
| --- | --- | --- | --- |
| `tblTitulos` | 440.069 | Títulos recebidos e distribuídos (1998–2026) | Sim |
| `tblDistribuicao` | 90.870 | Grade diária de sorteio (data × cartório × faixa) | Opcional (histórico) |
| `tblDevedores` | 50.975 | Cadastro de devedores | Sim |
| `tblDevSolidarios` | 8.869 | Devedores solidários por título, com a linha original da remessa | Sim |
| `tblProtesto` | 3.519 | Títulos digitados para protesto (2005–2008, todos com situação 0) | Não (sistema desativado) |
| `tblApresentantes` | 2.834 | Apresentantes (bancos, empresas, pessoas) | Sim |
| `tblContadorCertidoes` | 386 | Certidões emitidas (selo, validador) | Não, fora do escopo |
| `tblNaturezas` | 64 | Espécies de título (DM, CDA, NP…) | Sim, só para mapear |
| `tblFaixasItens` | 6 | Faixas de valor do sorteio | Sim, só para conferir |
| `tblCartorios` | 3 | Cartórios que recebem a distribuição | Sim |
| `tblTiposDocumento` | 3 | 1 = CGC, 2 = CPF, 3 = RG | Sim, só para mapear |
| `tblEmpresa` | 1 | O próprio cartório distribuidor (município, ofício, valores de custas) | Sim |
| `tblOficios`, `tblBncRef`, `tblComp`, `tblTableIDs` | ≤ 16 | Ofícios judiciais, apelidos de banco, códigos de compensação, contadores de ID | Não |
| `tblUsers`, `tblSecurity*`, `tblDefaults`, `tblErrors` | — | Segurança e mensagens do framework VB6 | Não |

Não há chaves estrangeiras declaradas. As ligações são por convenção:
`tblTitulos.iCodApresentante → tblApresentantes.iCodigo`, `iCodDevedor → tblDevedores.iCodigo`,
`iCodNatureza → tblNaturezas.iCodigo`, `iCodCartorio → tblCartorios.iCodigo` e
`tblDevSolidarios.iprotocolo → tblTitulos.iCodigo`. Os próximos IDs ficam em `tblTableIDs`
(por exemplo `tblTitulos = 443776`), e não em AutoNumeração.

A base de Pacatuba também tem dezenas de tabelas `Erros de conversão*`, sobras de importações
antigas do Access, que devem ser ignoradas. A base de São Gonçalo não tem `tblBncRef`.

## Apresentantes

Os apresentantes precisam ser importados **por empresa**. O código de compensação só
identifica a mesma entidade entre bases quando é um banco de verdade.

`tblApresentantes` (chave `iCodigo`) já tem quase as mesmas colunas que o `cad_apresenta` do
app (`scnpj`, `scep`, `scidade`, `sestado`, `scontato`, `sfone`, `scodcompensacao`). Isso
sugere que as duas tabelas vêm da mesma linhagem.

| SIAC `tblApresentantes` | Destino `cad_apresenta` | Observação |
| --- | --- | --- |
| `iCodigo` (int) | `codigo` (varchar 6) | Chave local da base; colide entre empresas e com Fortaleza |
| `iCodCompensacao` (int) / `sCodCompensacao` (text 6) | `scodcompensacao` | `sCodCompensacao` foi criado no SIAC para integrar com sistemas externos, porque o código pode ser alfanumérico (ex.: `ATH`) e `iCodCompensacao` é numérico; a integração usava um ou o outro. No destino os dois viram **um campo só**, `scodcompensacao`: se `sCodCompensacao` tiver valor, é ele que é importado; senão vale `iCodCompensacao`, formatado com 3 dígitos (`1` → `001`) como no header da remessa. É a mesma prioridade usada no preenchimento dos apresentantes de Fortaleza (`codalfa` antes do código numérico, ver `docs/manutencao_dados.md`) |
| `sNome` (50) | `nome` (30) | 1.259 de 2.834 nomes em Maracanaú passam de 30 caracteres: truncar ou aumentar a coluna |
| `sEndereco` (40) | `endereco` (30) | Truncamento |
| `sCNPJ` | `scnpj` | No destino está vazio em todos os 4.742 apresentantes |
| `sCep`, `sCidade`, `sEstado` | `scep`, `scidade`, `sestado` | Direto |
| `sCONTATO`, `sFONE` | `scontato`, `sfone` | Direto |
| `sBanco` (`S`/`N`/vazio) | `tipo` | O destino usa `B`/`E`; confirmar a regra |
| `sPagaCustaAntecipada` | `scustaantecipada` | Direto |
| `bIsentos`, `bDistElet`, `bCenprot`, `bValCDA`, `sPermiteDevedorOutraPraca` | — | Sem coluna no destino |

**Casamento com o cadastro atual.** Cruzando `scodcompensacao` com os 4.742 apresentantes de
Fortaleza, 1.343 dos 2.834 de Maracanaú "casam", mas só 351 têm nome parecido. O resto é
coincidência de numeração local: o 909 é uma usinagem no SIAC e uma agência de turismo no
destino, e o 100 é a Notarial Consultoria em Pacatuba e o TJ-CE em Fortaleza. Nas outras bases
a proporção é parecida. Por CNPJ não dá para casar, porque o destino não tem CNPJ.

Cada base também tem de 6 a 16 códigos de compensação repetidos entre apresentantes
diferentes. Então nem dentro da mesma base `scodcompensacao` é único.

**Órfãos.** Em Maracanaú, 52.671 títulos apontam para apresentantes que não existem mais, 99%
deles anteriores a 2016. Os maiores são o código 2 (35.755 títulos, sem nome gravado no
título), o 143 (Caixa, 11.623), o 404 (Bradesco Ag. Ceasa, 1.197) e o 616 (Coelce, 881). Nas
outras bases são no máximo 5 títulos. A proposta é criar um apresentante "recuperado" por
código órfão, com o nome mais frequente em `tblTitulos.sNomeApresentante`.

## Devedores e devedores solidários

Devedores mapeiam direto para `cad_devedor`, cuja chave é o próprio documento (`tipo_doc` +
`cpf_cgc`), e não um código local. Os solidários mapeiam quase 1:1 para `tbldevedorsolidario`.

**Devedores** (`tblDevedores`, chave `iCodigo`, 50.975 linhas em Maracanaú):

| SIAC | Destino `cad_devedor` | Observação |
| --- | --- | --- |
| `iCodTipoDocumento` 1 / 2 / 3 / −1 | `tipo_doc` `CGC` / `CPF` / `CI` / ? | Os 24 com −1 não têm tipo: deduzir pelo tamanho do documento (11 = CPF, 14 = CNPJ) |
| `sNumDocumento` (14) | `cpf_cgc` (14) | Sempre com 14 posições; CPF vem com zeros à esquerda (padronizar como o destino grava). 8 têm pontuação |
| `sNome` (60) | `nome` (50) | Nenhum passa de 50 após `Trim` |
| `sEndereco` (60) + `sComplemento` | `endereco` (35) | 7.321 endereços passam de 35 caracteres: truncar ou aumentar |
| `sBairro`, `sCep` | `sbairro`, `cep` | Direto |
| `sCidade`, `sEstado` | — | Sem coluna em `cad_devedor` (ficam só no título) |
| `sObservacoes` | `obs` (35) | Direto |
| `iCodigo` | — | Usado só para ligar títulos e solidários durante a importação |

Há 328 documentos repetidos em `tblDevedores`, ou seja, o mesmo CPF/CNPJ com mais de um
`iCodigo`. No destino eles viram uma linha só; fica o cadastro mais recente.

Com uma base por empresa (recomendado, ver [Separação por empresa](#separação-por-empresa)),
cada base tem seu `cad_devedor` e a carga é um insert simples. Se for adotada a base única, o
`cad_devedor` passa a ser compartilhado com Fortaleza. Nesse caso, um devedor que já exista
**não deve ser sobrescrito**: insere-se só se não existir, já que nome e endereço vão também
no título.

O título do SIAC guarda cópia do documento do devedor, e em 5.917 títulos ela difere do
cadastro (o devedor foi editado depois). Vale o documento do título. Os 2.047 títulos sem
devedor cadastrado usam o nome e o documento gravados no próprio título, exceto 1.095 antigos
sem nome em lugar nenhum.

**Devedores solidários** (`tblDevSolidarios`, 8.869 linhas, sem chave declarada):

| SIAC | Destino `tbldevedorsolidario` |
| --- | --- |
| `iprotocolo` | `protocolo` (com o prefixo da empresa, ver Títulos) |
| `sNumDocumento` + tipo do devedor (`iCodDevedor`) | `cpf_cgc` + `tipo_doc` |
| `sNumTitulo`, `sNossoNumero`, `sEspecieTitulo` | `snumtitulo`, `snossonumero`, `especie` |
| `sNomeArquivoTexto`, `iSql` | `snomearquivotexto`, `isql` |
| `sRegistro` (memo) | `sregistro` (650); nenhum passa de 650 |

Setenta e seis solidários apontam para títulos que não existem mais e devem ser descartados. O
nome e o endereço do solidário não têm coluna própria: ficam na linha `sRegistro`, como já
acontece no destino (ver `docs/devedores_solidarios_no_titulo.md`).

## Títulos

Cada linha de `tblTitulos` vira uma linha de `cad_titulos`. Quando o título veio de arquivo,
ela vira também uma linha de `tblremessas`, o que vale para 174.331 dos 440.069 títulos de
Maracanaú: os que têm `sRegistro`, sempre com 600 posições. O título do SIAC é
"desnormalizado", com cópia de apresentante, devedor e sacador, o que facilita a carga.

| SIAC `tblTitulos` | Destino `cad_titulos` | Observação |
| --- | --- | --- |
| `iCodigo` | `protocolo` (10) | `<cartório><distribuidor><iCodigo com 8 dígitos>`, mesma convenção de `DistribuicaoTitulos` (ex.: `11` + `00085817`). Ver [Separação por empresa](#separação-por-empresa) |
| `iCodTipoDocumento`, `sNumDocumento` | `tipo_doc`, `cpf_cgc` | Do próprio título, não do cadastro (diferem em 5.917) |
| `sNumTitulo` (20) | `num_tit` (15) | 26 passam de 15 caracteres |
| `iCodNatureza` → `tblNaturezas.sAbreviacao` | `tipo_tit` | Via `TipoTit.find_by(abrevia:)`, como faz o importador. Faltam no destino: ATC, BB, CA, CCB, CE, CFC, CFI, CL, CMI, ILF, NF |
| `dtVencimento`, `dtRecebimento`, `dtDistribuicao`, `dtEmissao` | `dat_venc`, `dat_rece`, `dat_dist`, `dat_emissao` | Direto. `dat_rece` é obrigatório e está sempre preenchido |
| `cValor` | `valor` | Direto |
| `iCodCartorio` (0–3) | `cartorio` | Código do cartório da empresa; 275 títulos com 0 nunca foram distribuídos |
| — | `oficio` | Distribuidor: a própria empresa (`1`) |
| `iCodApresentante` | `cod_apr` | `scodcompensacao` do apresentante importado (regra de município fora de Fortaleza) |
| `sNomeApresentante` | `nome_apr` (45) | Vazio nos títulos antigos: usar o nome do apresentante |
| `sNomeDevedor` | `devedor` (50) | Vazio em 99.085 títulos antigos: usar `tblDevedores.sNome` |
| `sEnderecoDevedor`, `scep`, `sCidade`, `sEstado` | `senddevedor`, `scepdevedor`, `sciddevedor`, `sufdevedor` | Direto |
| `sDocSacador`, `sEndSacador`, `sCepSacador`, `sCidadeSacador`, `sUfSacador` | `sdocsacador`, `sendsacador`, `scepsacador`, `scidsacador`, `sufsacador` | Direto |
| `sCedente` (50) | `cedente` (45) | 10.208 passam de 45 caracteres |
| `sNomeArquivoTexto`, `iSqlArquivo` | `snomearquivotexto`, `isql` | Direto (`isql` texto → inteiro) |
| `iCodIrregularridade` | `icodirregularidade` | Códigos 15, 16, 26, 29, 39, 50 e 70 em 38 títulos; conferir com `irregularidades` |
| `sProtestoMotivoFalencia` | `sefeitofalencia` | Vazio → `Y`, como no importador |
| `iSituacao` | `status` | Ver abaixo |

**Situação.** O SIAC acompanha o título depois da distribuição; o destino não. Os rótulos vêm
de `TitulosNew.frm`:

| `iSituacao` | Significado | Títulos (Maracanaú) |
| --- | --- | --- |
| 1 | Em cartório | 355.125 |
| 9 | Pago | 46.324 |
| 10 | Devolvido | 15.834 |
| 8 | Cancelado | 12.717 |
| 15 | Sem rótulo no código | 9.511 |
| 0 | Para distribuição | 275 |
| 14 | Sem rótulo no código | 231 |
| 5 | Irregular sem custas | 34 |
| 12 | Sustado | 11 |
| 6 | Irregular com custas | 7 |

`cad_titulos.status` hoje só tem `G` ou vazio. Para não perder a situação, a data dela
(`dtCancelamento`, `dtBaixa`) e a baixa (`sBaixa`, `cValorBaixa`), o caminho é criar colunas
novas ou uma tabela auxiliar.

**O que fica de fora.** Não têm destino hoje: selos e validadores (`sNumeroSelo*`,
`sSerieSelo*`, `sSD*`), livro e folha (`sLivro`, `iFolha`), atendimento (`sNoAtendimento*`),
nosso número, agência/código do cedente, aceite, contrato/parcela, `bCustasPagasApresentacao`
e `sNomeArqBaixa`. A recomendação é guardar a linha completa do SIAC num campo JSON de uma
tabela de staging, para consulta futura.

**Remessas.** Para cada título com `sRegistro`, gravar em `tblremessas` (`codapr` = `cod_apr`,
`snomearquivotexto`, `isql`, `datarem` = `dtRecebimento`, `sregistro`). São 18.415 arquivos
distintos. Dezesseis pares (arquivo, sequencial) se repetem, o que fere a chave
`(codapr, snomearquivotexto, isql)`; manter o primeiro e registrar o resto.

## Demais tabelas

As tabelas de apoio são pequenas. A única que pede decisão de modelagem é a de cartórios,
porque o SIAC e o app distribuem de formas diferentes.

| SIAC | Destino | Como mapear |
| --- | --- | --- |
| `tblEmpresa` (1 linha) | `cad_empresa` (1 linha) | `sNomeEmpresa`, `sFantasia`, endereço, `sCodMunicipio`, `iNoOficio`, `sLivro`/`iFolha`/`iQtdeFolhas`/`iQtdeTitulosFolha`, `bseloDigital` têm par direto. Os campos de custas (`cValor*`, `cEmol*`, `cAFaadep`…) não têm coluna |
| `tblCartorios` (2–3 por empresa) | `cad_protesto` | `iCodigo` → `pro_id`, `sNome` → `pro_cartorio`, `sOficial` → `pro_oficial`, `sFone` → `pro_fone`. Falta `pro_email` (obrigatório no destino), que o SIAC não tem |
| — | `cad_distribuidor` | O SIAC tem um distribuidor só, a própria empresa. Criar `dis_id = 1` |
| `tblDistribuicao` (data × cartório × sequencial) | `tbldistribuicao` (data × distribuidor × cartório × sequencial) | Direto, com `icoddistr = 1`. Opcional: só serve de histórico do sorteio |
| `tblFaixasItens` (6 faixas) | `cad_faixas` (A–F) | Os limites são idênticos aos do destino (0,01–14,20 … 851,49+). `num_cart` precisa ser configurado por empresa |
| `tblNaturezas` (64) | `cad_tipostit` / `cad_especies` | Por sigla (`sAbreviacao`). Criar as 11 siglas que faltam |
| `tblTiposDocumento` | `cad_tipodoc` | 1 → `CGC`, 2 → `CPF`, 3 → `CI` |
| `tblProtesto` | — | Não importar: é um módulo de protesto antigo, parado desde 2008 |
| `tblOficios` | — | Anotações de ofícios judiciais por devedor (ex.: suspensão de protesto). Avaliar se viram observação do devedor |

Na distribuição, o SIAC sorteia entre os 2 ou 3 cartórios (ofícios) do município. O app
sorteia cartório de protesto × distribuidor, entre 10 cartórios e 3 distribuidores de
Fortaleza. Para o histórico, basta tratar a empresa como distribuidor único. Se o app for
**operar** a distribuição dessas empresas daqui para frente, `DistribuicaoTitulos` precisa
funcionar com um distribuidor só.

## Separação por empresa

Recomendação: **uma base Postgres por empresa**, com o mesmo código do app, do mesmo jeito que
o SIAC já faz com um `.mdb` por empresa.

O app já foi desenhado assim. `cad_empresa` tem uma linha só, e a regra de `cod_apr` já muda
conforme `cad_empresa.scodmunicipio` seja ou não Fortaleza (`RemessaImporter`,
`Apresentante.resolver_por_cod_apr`). Cada base nova recebe a linha de `tblEmpresa`
correspondente, e a empresa fica definida pela própria base.

| Critério | A. Uma base por empresa (recomendado) | B. Base única com coluna `emp_id` |
| --- | --- | --- |
| Mudança de schema | Nenhuma | `emp_id` em `cad_titulos`, `cad_apresenta`, `tblremessas`, `tbldevedorsolidario`, `tbldistribuicao`, `cad_protesto`, `cad_distribuidor`, `cad_faixas`, `cad_empresa` + chaves compostas |
| Mudança de código | Escolher a base: por deploy (`CENTRAL_DB_NAME`) ou por subdomínio, com sharding do Rails (`connected_to(shard:)`) | Escopo `emp_id` em todo controller, service e relatório; `Empresa.take` vira empresa corrente |
| Protocolo | Sem colisão: `<cartório>1<iCodigo 8 dígitos>` | Prefixo por empresa, o que quebra a convenção de 10 caracteres usada na distribuição e na exportação |
| Apresentantes e cartórios | Códigos locais preservados | Precisam de `emp_id` na chave |
| Sistema VB6 de Fortaleza | Não enxerga nada novo | Lê as mesmas tabelas e passaria a ver títulos de outros municípios em listagens, distribuição e exportação |
| Visão consolidada | Exige consulta entre bases (ex.: `postgres_fdw`) | Nativa |
| `cad_devedor` | Um por base, com devedores duplicados entre empresas | Compartilhado |

O ponto decisivo é o VB6 de Fortaleza. Ele grava diretamente em `cad_titulos` e não conhece
`emp_id`, então a opção B exigiria mudar também o sistema desktop.

Nomes sugeridos para as bases: `distrititulos_maracanau`, `distrititulos_itapipoca`,
`distrititulos_pacatuba` e `distrititulos_sgamarante`, todas no mesmo servidor e criadas com
`db:schema:load`.

## O que é necessário para funcionar

São três frentes: ler o Access, preparar as bases de destino e ajustar o app. Nenhuma delas
exige mexer no SIAC.

**Leitura das bases Access**

- O Ruby não lê `.mdb` direto. A leitura funcionou nesta análise pelo driver **Jet 4.0 de 32
  bits do Windows** (PowerShell em `C:\Windows\SysWOW64`,
  `Provider=Microsoft.Jet.OLEDB.4.0;Mode=Read`). A alternativa no Linux é o `mdbtools`
  (`sudo apt install mdbtools`, depois `mdb-export`), que não está instalado.
- Por isso a importação fica em duas etapas: um script de **extração** gera um CSV UTF-8 por
  tabela e por base, e um rake task do app faz a **carga**. Assim o app não depende de driver
  Windows.
- O SIAC continua em uso: as bases de Pacatuba e de Maracanaú foram alteradas em novembro de
  2026. A extração deve ler uma **cópia** do `.mdb`, nunca o arquivo em uso, para não disputar
  o lock (`.ldb`) com o VB6.
- Os textos vêm com espaços à direita, então é preciso aplicar `strip` em todos os campos. As
  datas "vazias" do Access aparecem como `30/12/1899` (ex.: `tblProtesto.dtSituacao`) e devem
  virar `NULL`.

**Bases de destino**

- Servidor Postgres 9.4.5, encoding WIN1252 (`Portuguese_Brazil.1252`). As bases novas devem
  usar o mesmo encoding. O Rails conecta em `unicode` e o Postgres converte, então acentos
  chegam certos se o CSV estiver em UTF-8.
- Criar uma base por empresa e carregar `db/schema.rb` (`db:schema:load`), preservando as
  sequences avulsas (`seq_protocolo` etc.).
- Copiar os cadastros de referência de Fortaleza que não vêm do SIAC: `cad_tipodoc`,
  `cad_especies`, `cad_tipostit`, `irregularidades`, `tblferiados`, `tblatos`, `cad_faixas`.
- Ajustar `seq_protocolo` em cada base para depois do maior `iCodigo` importado, para que
  remessas novas não colidam.

**Mudanças no app**

- [ ] Rake task `siac:importar EMPRESA=maracanau DIR=...`, idempotente (upsert por
  `protocolo`), para poder repetir a carga até a virada
- [ ] Escolha da base por empresa: só variável de ambiente, se for um deploy por empresa, ou
  sharding por subdomínio, se for um deploy único
- [ ] Aumentar colunas que truncam dados do SIAC, ou aceitar o truncamento:
  `cad_apresenta.nome` 30→50, `cad_devedor.endereco` 35→60, `cad_titulos.cedente` 45→50,
  `cad_titulos.num_tit` 15→20
- [ ] Guardar a situação pós-distribuição (pago, cancelado, devolvido, sustado, baixa), se o
  app precisar mostrá-la: colunas novas em `cad_titulos` ou tabela `siac_titulo_situacoes`
- [ ] Tabela de staging `siac_titulos_originais` (protocolo + JSON com a linha inteira do
  SIAC), para não perder selos, livro/folha e custas
- [ ] Se o app passar a **operar** a distribuição dessas empresas: `DistribuicaoTitulos` com um
  único distribuidor e `ExportadorTitulos` sem a regra de Fortaleza
- [ ] Registrar a carga em `docs/manutencao_dados.md`, como as outras manutenções diretas no
  banco

## Plano de importação e questões em aberto

Comece pela menor base, São Gonçalo do Amarante (30.715 títulos), como piloto. Depois vão
Pacatuba, Itapipoca e, por último, Maracanaú (440.069). Para cada empresa, nesta ordem, porque
cada passo usa os códigos gerados no anterior:

1. Copiar o `.mdb` da empresa e extrair as 10 tabelas de negócio para CSV UTF-8.
2. Criar a base `distrititulos_<empresa>`, rodar `db:schema:load` e copiar os cadastros de
   referência.
3. `cad_empresa` a partir de `tblEmpresa`.
4. `cad_protesto` (de `tblCartorios`), `cad_distribuidor` (`dis_id = 1`) e `cad_faixas`.
5. `cad_tipostit`/`cad_especies`: criar as siglas de `tblNaturezas` que faltam.
6. Apresentantes, incluindo os "recuperados" para códigos órfãos. Guardar o mapa
   `iCodigo → scodcompensacao`.
7. Devedores: deduplicar por documento e inferir o tipo quando for −1.
8. Títulos, em lotes de 5.000 com `insert_all`, usando o mapa de protocolo
   `<cartório>1<iCodigo>`.
9. `tblremessas`, para os títulos com `sRegistro`.
10. Devedores solidários, descartando os que apontam para título inexistente.
11. `tbldistribuicao`, se o histórico da grade for desejado.
12. Ajustar `seq_protocolo` e conferir: contagem por ano e por situação, soma de `valor` igual
    à do SIAC e 20 protocolos sorteados conferidos na tela.

**Questões em aberto**

- [ ] Uma base por empresa (A) ou base única com `emp_id` (B)?
- [ ] O SIAC será desligado numa data de virada (carga única) ou continuará rodando em
  paralelo (carga repetida)?
- [ ] O app vai **operar** essas empresas (importar remessas, distribuir, exportar) ou só
  consultar o histórico?
- [ ] O que são as situações 14 e 15 (9.742 títulos em Maracanaú)? Não há rótulo no código
  VB6.
- [ ] Quem é o apresentante 2 de Maracanaú: 35.755 títulos de 1998–2005, sem cadastro e sem
  nome no título?
- [ ] Qual e-mail usar em `cad_protesto.pro_email` (obrigatório) para os cartórios do SIAC?
- [ ] Como `sBanco` (`S`/`N`/vazio) se traduz em `cad_apresenta.tipo` (`B`/`E`)?
- [ ] Confirmar que as 4 bases listadas no Resumo são as vigentes. Ficam de fora as cópias e
  backups em `Dados\AF`, `Dados\dados`, `AFdistrititulos.mdb`, `cafDistriTitulos.mdb` e
  `SIAC-Protesto\Dados\*.mdb`, além dos `Siac.mdb`, que são do sistema de protesto e não da
  distribuição.
