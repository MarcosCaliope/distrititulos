# Ports the "Exportar" button (cmdImportar_Click) from the legacy VB6 form
# frmExportaTitulos.frm: para uma data de distribuição, gera um arquivo de remessa de
# exportação de largura fixa por cartório de protesto (cad_protesto) x apresentante, grava uma
# linha em tblarquivos por arquivo gerado, e devolve a lista de arquivos gerados. Record types
# (posição 1): "0" header, "1" título (+ um por devedor solidário), "9" trailer.
#
# Mudanças deliberadas em relação ao legado (ver docs/exportacao_titulos.md para detalhes):
# - apresentante/pasta de depósito localizados via cad_apresenta (não mais cad_bancos.cd2),
#   mesma mudança já feita na importação (RemessaImporter) — cad_titulos.cod_apr guarda ou
#   cad_apresenta.codigo ou cad_apresenta.scodcompensacao dependendo de
#   cad_empresa.scodmunicipio (ver Apresentante.resolver_por_cod_apr, mesma regra usada por
#   RemessaImporter#call). Já o código do portador escrito no arquivo (header/detalhe/trailer/
#   nome do arquivo) é sempre cad_apresenta.scodcompensacao, independente de qual campo o
#   cod_apr representa.
# - tipo_tit excluído é configurável (cad_empresa.stipotitpadraodev, cai em "*" se vazio) em
#   vez do "*" hardcoded do legado — exceto na decisão de imprimir irregularidade em
#   GeraDetalhe/GeraSolidario, que no legado sempre comparava com o literal "*" (preservado).
# - pasta de depósito: cad_empresa.spathdeposito se preenchido, senão cad_apresenta.sdeposito.
# - divide em vários arquivos quando cad_empresa.iquantidadetitporremessa está preenchido (>0),
#   um por fatia de títulos, cada um com seu próprio header/trailer recalculados. Isso
#   substitui a variante legada "Exportar Rem Grande" (cmdExpEspecia_Click, não portada) e o
#   bloco de divisão morto/comentado do formulário original.
# - tblarquivos.dist_id (sempre "0" no legado, que removeu a distinção por distribuidor) é
#   reaproveitado como índice da fatia ("0", "1", "2", ...) para não colidir a chave primária
#   quando um lote gera mais de um arquivo — o passo de e-mail não filtra por dist_id, então
#   isso não muda quais arquivos são anexados.
# - não replica o filtro cad_bancos.bngera do modo "T" (sem equivalente em cad_apresenta hoje).
#
# Fora de Fortaleza (empresas vindas do SIAC, cad_empresa.scodmunicipio <> 2304400), o arquivo
# segue o layout que o SIAC gera (frmExportaTitulos.frm do SIAC), para os cartórios dessas
# empresas continuarem recebendo o mesmo formato. Ver "Layout do SIAC" abaixo e
# docs/exportacao_titulos.md.
class ExportadorTitulos
  MODOS = %w[apresentante todos avulso].freeze

  ArquivoGerado = Struct.new(:cod_apr, :pro_id, :caminho, :nome, keyword_init: true)
  Result = Struct.new(:success, :errors, :arquivos_gerados, keyword_init: true) do
    def success?
      success
    end
  end

  ESPECIES_INDICACAO = %w[DMI DRI CBI].freeze
  # Sempre forçado, não vem de cad_empresa.scodmunicipio — comentário do legado: "estou
  # forçando o codigo do municipio pq a CEF não manda essa informação".
  MUNICIPIO_FORCADO = "2304400"
  MUNICIPIO_FORTALEZA = "2304400"
  # Campo "Versão do Layout" do padrão Febraban (posição 90-92 do header) — constante da
  # própria especificação ("043Febraban.pdf", Layout Único v4.3), não um código de portador.
  VERSAO_LAYOUT = "043"

  def initialize(dat_distribuicao:, modo:, codigo_apresentante: nil)
    @dat_distribuicao = parse_data(dat_distribuicao)
    @modo = modo.to_s
    @codigo_apresentante = codigo_apresentante.to_s.strip.upcase.presence
    @arquivos_gerados = []
    @empresa = Empresa.take
    @especies = {}
  end

  def call
    erros = validar
    return Result.new(success: false, errors: erros, arquivos_gerados: []) if erros.any?

    ApplicationRecord.transaction do
      codigos_apresentante.each do |cod_apr|
        apresentante = resolver_apresentante(cod_apr)
        pasta = pasta_deposito(apresentante)
        next if pasta.blank?

        Protesto.where(ativa_sc_titulos: true).order(:pro_id).find_each do |protesto|
          titulos = titulos_para(cod_apr, protesto).order(:isql).to_a
          next if titulos.empty?

          gerar_arquivos(cod_apr: cod_apr, apresentante: apresentante, protesto: protesto, titulos: titulos, pasta: pasta)
        end
      end
    end

    Result.new(success: true, errors: [], arquivos_gerados: @arquivos_gerados)
  end

  private

  def modo_avulso?
    @modo == "avulso"
  end

  def parse_data(valor)
    valor.present? ? Date.parse(valor.to_s) : nil
  rescue ArgumentError, TypeError
    nil
  end

  def validar
    return [ "Data de distribuição inválida." ] if @dat_distribuicao.nil?
    return [ "Modo inválido." ] unless MODOS.include?(@modo)
    return [ "Informe o código do apresentante." ] if @modo == "apresentante" && @codigo_apresentante.blank?
    if @modo == "apresentante" && resolver_apresentante(@codigo_apresentante).nil?
      return [ "Apresentante não cadastrado, favor verificar." ]
    end
    return [ "Não existem protestos ativos para distribuição de títulos (cadastro de Protestos)." ] unless Protesto.where(ativa_sc_titulos: true).exists?
    return [ "Não existem títulos para exportar nesta data." ] unless titulos_existem?

    []
  end

  def titulos_existem?
    protestos = Protesto.where(ativa_sc_titulos: true).to_a
    codigos_apresentante.any? do |cod_apr|
      protestos.any? { |protesto| titulos_para(cod_apr, protesto).exists? }
    end
  end

  def tipo_tit_excluido
    @empresa&.stipotitpadraodev.presence || "*"
  end

  def codigos_apresentante
    case @modo
    when "apresentante" then [ @codigo_apresentante ]
    when "avulso" then [ "0" ]
    when "todos"
      titulos = Titulo.where(dat_dist: @dat_distribuicao)
      titulos = titulos.where.not(status: "G") unless layout_siac?
      titulos
        .where.not(tipo_tit: tipo_tit_excluido)
        .where.not(cod_apr: "0")
        .distinct
        .pluck(:cod_apr)
        .compact
    else
      []
    end
  end

  def titulos_para(cod_apr, protesto)
    base = Titulo.where(dat_dist: @dat_distribuicao, cartorio: protesto.pro_id).where.not(tipo_tit: tipo_tit_excluido)
    if modo_avulso?
      base.where(status: "G")
    elsif layout_siac?
      # O SIAC exporta os títulos digitados junto com os do apresentante.
      base.where(cod_apr: cod_apr)
    else
      base.where.not(status: "G").where(cod_apr: cod_apr)
    end
  end

  def pasta_deposito(apresentante)
    @empresa&.spathdeposito.presence || apresentante&.sdeposito.presence
  end

  # Mesma regra de RemessaImporter#call: cad_titulos.cod_apr guarda cad_apresenta.codigo quando
  # a empresa é o próprio município (cad_empresa.scodmunicipio = 2304400), senão
  # cad_apresenta.scodcompensacao.
  def resolver_apresentante(cod_apr)
    Apresentante.resolver_por_cod_apr(cod_apr)
  end

  def gerar_arquivos(cod_apr:, apresentante:, protesto:, titulos:, pasta:)
    tamanho_lote = @empresa&.iquantidadetitporremessa.to_i
    lotes = tamanho_lote.positive? ? titulos.each_slice(tamanho_lote).to_a : [ titulos ]

    lotes.each_with_index do |chunk, indice|
      @sequencial = 1
      contagens = calcular_contagens(chunk)
      no_portador, nome_portador, no_remessa, agencia_centralizadora =
        if layout_siac? && !modo_avulso?
          dados_portador_siac(cod_apr, apresentante, chunk)
        else
          dados_portador(cod_apr, apresentante, chunk.last)
        end
      nome_arquivo =
        if layout_siac? && !modo_avulso?
          nome_arquivo_siac(cod_apr: cod_apr, apresentante: apresentante, protesto: protesto, indice: indice)
        else
          nome_arquivo(chunk: chunk, protesto: protesto, indice: indice, no_portador: no_portador)
        end

      linhas = [ linha_header(no_portador: no_portador, nome_portador: nome_portador, no_remessa: no_remessa,
                               agencia_centralizadora: agencia_centralizadora, contagens: contagens) ]

      chunk.each do |titulo|
        if modo_avulso?
          linhas.concat(linhas_avulso(titulo))
        elsif layout_siac? && titulo.status == "G"
          linhas << linha_digitado_siac(titulo, no_portador, apresentante)
        else
          linha = linha_detalhe(titulo, no_portador)
          linhas << ajustar_detalhe_siac(linha, titulo, no_portador, apresentante) if linha
          DevedorSolidario.where(protocolo: titulo.protocolo).order(:isql).each do |solidario|
            linha_sol = linha_solidario(titulo, solidario)
            linhas << ajustar_detalhe_siac(linha_sol, titulo, no_portador, apresentante) if linha_sol
          end
        end
      end

      @sequencial += 1
      linhas << linha_trailer(cod_apr: cod_apr, no_portador: no_portador, nome_portador: nome_portador, contagens: contagens)
      linhas[0] = ajustar_header_siac(linhas[0], cod_apr, apresentante) if layout_siac? && !modo_avulso?

      caminho = File.join(pasta, nome_arquivo)
      File.write(caminho, linhas.join("\n") + "\n")

      registro = TblArquivo.find_or_initialize_by(pro_id: protesto.pro_id, dist_id: indice.to_s, data: @dat_distribuicao, cod_apr: cod_apr)
      registro.spatharq = remove_acentos(caminho)
      registro.spath = nome_arquivo
      registro.save!

      @arquivos_gerados << ArquivoGerado.new(cod_apr: cod_apr, pro_id: protesto.pro_id, caminho: caminho, nome: nome_arquivo)
    end
  end

  def calcular_contagens(chunk)
    qtde_titulos = chunk.size
    qtde_indicacoes = chunk.count { |t| ESPECIES_INDICACAO.include?(especie_abrevia(t.tipo_tit)) }
    qtde_originais = qtde_titulos - qtde_indicacoes
    qtde_solidarios = modo_avulso? ? 0 : DevedorSolidario.where(protocolo: chunk.map(&:protocolo)).count
    qtde_registros = qtde_titulos + qtde_solidarios
    soma_valor = chunk.sum { |t| t.valor.to_f }
    soma_seguranca = qtde_indicacoes + qtde_originais + qtde_titulos + qtde_registros
    [ qtde_titulos, qtde_indicacoes, qtde_originais, qtde_registros, soma_valor, soma_seguranca ]
  end

  def dados_portador(cod_apr, apresentante, ultimo_titulo)
    if modo_avulso?
      return [ "000", campo_string("EVENTUAL", 40), "000000", "000000" ]
    end

    # O código do portador escrito no arquivo é sempre o scodcompensacao do apresentante — cod_apr
    # pode ser cad_apresenta.codigo em vez disso (ver #resolver_apresentante), então não dá pra
    # usar cod_apr direto aqui. Cai em cod_apr só se o apresentante não for encontrado (dado
    # inconsistente — título referenciando um apresentante que não existe mais).
    codigo_portador = apresentante&.scodcompensacao.presence || cod_apr

    remessa = Remessa.where(codapr: cod_apr, snomearquivotexto: ultimo_titulo.snomearquivotexto.to_s.strip).order(:isql).first
    no_portador = numerico?(codigo_portador) ? campo_numerico(codigo_portador, 3) : campo_string(codigo_portador, 3)
    return [ no_portador, campo_string("", 40), "000000", "000000" ] unless remessa

    reg = remessa.sregistro.to_s
    [ no_portador, campo(reg, 5, 40), campo(reg, 62, 6), campo(reg, 84, 6) ]
  end

  def nome_arquivo(chunk:, protesto:, indice:, no_portador:)
    if modo_avulso?
      ext = ".#{@dat_distribuicao.strftime('%y')}#{protesto.pro_id}1"
    else
      ultimo = chunk.last
      sufixo = ultimo.snomearquivotexto.to_s.strip[-4, 4].to_s.rjust(4, "0")
      ext = "#{sufixo[0, 3]}#{protesto.pro_id}#{sufixo[3, 1]}"
    end

    base = "D#{no_portador}#{@dat_distribuicao.strftime('%d%m')}#{ext}"
    indice.positive? ? "#{base}#{indice}" : base
  end

  def linha_header(no_portador:, nome_portador:, no_remessa:, agencia_centralizadora:, contagens:)
    qtde_titulos, qtde_indicacoes, qtde_originais, qtde_registros, = contagens
    linha = +"0"
    linha << no_portador
    linha << nome_portador
    linha << Date.current.strftime("%d%m%Y")
    linha << "BFO" << "SDT" << "TPR"
    linha << campo_string(no_remessa, 6)
    linha << qtde_registros.to_s.rjust(4, "0")
    linha << qtde_titulos.to_s.rjust(4, "0")
    linha << qtde_indicacoes.to_s.rjust(4, "0")
    linha << qtde_originais.to_s.rjust(4, "0")
    linha << campo_string(agencia_centralizadora, 6)
    linha << VERSAO_LAYOUT << MUNICIPIO_FORCADO << (" " * 497)
    linha << "0001"
    linha
  end

  def linha_trailer(cod_apr:, no_portador:, nome_portador:, contagens:)
    _, _, _, _, soma_valor, soma_seguranca = contagens
    linha = +"9"
    linha << (numerico?(no_portador) ? campo_numerico(no_portador, 3) : campo_string(no_portador, 3))
    linha << nome_portador
    linha << Date.current.strftime("%d%m%Y")
    linha << campo_numerico(soma_seguranca, 5)
    linha << campo_moeda(soma_valor, 18)
    linha << (" " * 515)
    linha << (numerico?(cod_apr) ? campo_numerico(cod_apr, 6) : campo_string("000#{cod_apr}", 6))
    linha << campo_numerico(@sequencial, 4)
    linha
  end

  # Título não-avulso: relê a linha original importada (tblremessas.sregistro, pela chave
  # codapr+snomearquivotexto+isql do próprio título) e reaproveita a maior parte dos campos por
  # posição — só recalcula cartório/protocolo/tipo-ocorrência/data-ocorrência/irregularidade/
  # sequencial. Se a linha original não existir mais, não escreve nada (igual ao legado — o
  # título ainda entra nas contagens do header, mesmo sem linha de detalhe no corpo).
  def linha_detalhe(titulo, no_portador)
    remessa = Remessa.where(codapr: titulo.cod_apr, snomearquivotexto: titulo.snomearquivotexto.to_s.strip, isql: titulo.isql).first
    return nil unless remessa

    reg = remessa.sregistro.to_s
    @sequencial += 1
    @sc_cartorio = campo_numerico(titulo.cartorio, 2)
    @s_no_protocolo = campo_numerico(titulo.protocolo, 10)
    @s_tip_ocorr = campo_string(titulo.stipoocorrencia, 1)
    @s_irreg = titulo.tipo_tit == "*" ? campo_numerico(titulo.icodirregularidade, 2) : "  "
    custas = custas_padrao

    linha = +"1"
    linha << no_portador
    linha << campo(reg, 5, 15)
    linha << troca_arroba_apostrofo(campo(reg, 20, 45))
    linha << campo(reg, 65, 45)
    linha << campo(reg, 110, 14)
    linha << campo(reg, 124, 45)
    linha << campo(reg, 169, 8)
    linha << campo(reg, 177, 20)
    linha << campo(reg, 197, 2)
    linha << campo(reg, 199, 15)
    linha << campo(reg, 214, 3)
    linha << campo(reg, 217, 11)
    linha << campo(reg, 228, 8)
    linha << campo(reg, 236, 8)
    linha << campo(reg, 244, 3)
    linha << campo(reg, 247, 14)
    linha << campo(reg, 261, 14)
    linha << campo(reg, 275, 20)
    linha << campo(reg, 295, 1)
    linha << campo(reg, 296, 1)
    linha << campo(reg, 297, 1)
    linha << campo(reg, 298, 45)
    linha << campo(reg, 343, 3)
    linha << campo(reg, 346, 14)
    linha << campo(reg, 360, 11)
    linha << campo(reg, 371, 45)
    linha << campo(reg, 416, 8)
    linha << campo(reg, 424, 20)
    linha << campo(reg, 444, 2)
    linha << @sc_cartorio
    linha << @s_no_protocolo
    linha << @s_tip_ocorr
    linha << titulo.dat_rece.strftime("%d%m%Y")
    linha << campo_numerico(custas, 10)
    linha << campo(reg, 477, 1)
    linha << @dat_distribuicao.strftime("%d%m%Y")
    linha << @s_irreg
    linha << campo(reg, 488, 20)
    linha << campo_string(custas, 10)
    linha << campo(reg, 518, 6)
    linha << campo(reg, 524, 10)
    linha << campo(reg, 534, 5)
    linha << campo(reg, 539, 15)
    linha << campo(reg, 554, 3)
    linha << campo(reg, 557, 1)
    linha << campo(reg, 558, 8)
    linha << campo(reg, 566, 1)
    linha << campo(reg, 567, 1)
    linha << campo(reg, 568, 10)
    linha << campo(reg, 578, 11)
    linha << @dat_distribuicao.strftime("%d%m%Y")
    linha << (@sequencial >= 10_000 ? campo_numerico(@sequencial, 5) : campo_numerico(@sequencial, 4))
    linha
  end

  # Devedor solidário de um título não-avulso: relê a linha original do próprio solidário em
  # tblremessas (mesma mecânica de #linha_detalhe, mas pela chave isql do solidário) e
  # reaproveita cartório/protocolo/tipo-ocorrência/irregularidade já calculados por
  # #linha_detalhe para o título titular (@sc_cartorio/@s_no_protocolo/@s_tip_ocorr/@s_irreg).
  def linha_solidario(titulo, solidario)
    remessa = Remessa.where(codapr: titulo.cod_apr, snomearquivotexto: titulo.snomearquivotexto.to_s.strip, isql: solidario.isql).first
    return nil unless remessa

    reg = remessa.sregistro.to_s
    @sequencial += 1
    custas = custas_padrao

    linha = +""
    linha << campo(reg, 1, 4)
    linha << campo(reg, 5, 15)
    linha << campo(reg, 20, 45)
    linha << campo(reg, 65, 45)
    linha << campo(reg, 110, 14)
    linha << campo(reg, 124, 45)
    linha << campo(reg, 169, 8)
    linha << campo(reg, 177, 20)
    linha << campo(reg, 197, 2)
    linha << campo(reg, 199, 15)
    linha << campo(reg, 214, 3)
    linha << campo(reg, 217, 11)
    linha << campo(reg, 228, 8)
    linha << campo(reg, 236, 8)
    linha << campo(reg, 244, 3)
    linha << campo(reg, 247, 14)
    linha << campo(reg, 261, 14)
    linha << campo(reg, 275, 20)
    linha << campo(reg, 295, 1)
    linha << campo(reg, 296, 1)
    linha << campo(reg, 297, 1)
    linha << campo(reg, 298, 45)
    linha << campo(reg, 343, 3)
    linha << campo(reg, 346, 14)
    linha << campo(reg, 360, 11)
    linha << campo(reg, 371, 45)
    linha << campo(reg, 416, 8)
    linha << campo(reg, 424, 20)
    linha << campo(reg, 444, 2)
    linha << @sc_cartorio.to_s
    linha << @s_no_protocolo.to_s
    linha << @s_tip_ocorr.to_s
    linha << titulo.dat_rece.strftime("%d%m%Y")
    linha << campo_numerico(custas, 10)
    linha << campo(reg, 477, 1)
    linha << @dat_distribuicao.strftime("%d%m%Y")
    linha << @s_irreg.to_s
    linha << campo(reg, 488, 20)
    linha << campo_string(custas, 10)
    linha << campo(reg, 518, 6)
    linha << campo(reg, 524, 10)
    linha << campo(reg, 534, 5)
    linha << campo(reg, 539, 15)
    linha << campo(reg, 554, 3)
    linha << campo(reg, 557, 1)
    linha << campo(reg, 558, 8)
    linha << campo(reg, 566, 1)
    linha << campo(reg, 567, 1)
    linha << campo(reg, 568, 10)
    linha << (" " * 11)
    linha << @dat_distribuicao.strftime("%d%m%Y")
    linha << campo_numerico(@sequencial, 4)
    linha
  end

  # Título avulso/digitado (status "G", sem remessa original importada): monta os campos direto
  # de cad_titulos/cad_devedor, e uma linha igual a esta por devedor solidário (mesmo devedor
  # "pessoa" trocado pelo do solidário). Simplificação deliberada em relação ao legado: quando
  # cad_devedor não é encontrado, o legado pula um conjunto de campos diferente para a linha
  # titular (só endereço/CEP/cidade/UF) e para a linha solidária (nome/doc/RG também) — aqui as
  # duas seguem a mesma regra (só endereço/CEP/cidade/UF ficam de fora).
  def linhas_avulso(titulo)
    linhas = [ linha_avulso(titulo: titulo, tipo_doc: titulo.tipo_doc, cpf_cgc: titulo.cpf_cgc, nome_devedor: titulo.devedor, cont_dev: 1) ]

    cont = 1
    DevedorSolidario.where(protocolo: titulo.protocolo).order(:isql).each do |solidario|
      cont += 1
      devedor_sol = Devedor.find_by(tipo_doc: solidario.tipo_doc, cpf_cgc: solidario.cpf_cgc)
      linhas << linha_avulso(titulo: titulo, tipo_doc: solidario.tipo_doc, cpf_cgc: solidario.cpf_cgc, nome_devedor: devedor_sol&.nome, cont_dev: cont)
    end

    linhas
  end

  def linha_avulso(titulo:, tipo_doc:, cpf_cgc:, nome_devedor:, cont_dev:)
    @sequencial += 1
    especie = especie_abrevia(titulo.tipo_tit)
    emissao = titulo.dat_emissao || titulo.dat_venc
    custas = custas_padrao
    devedor = Devedor.find_by(tipo_doc: tipo_doc, cpf_cgc: cpf_cgc)
    bairro_dev = devedor&.sbairro.presence || (" " * 20)

    linha = +"1000"
    linha << "123456789012345"
    linha << campo_string(texto(titulo.cedente), 45)
    # Sacador/credor: títulos avulsos não costumam ter cad_titulos.sacador preenchido, por isso
    # o cedente é a reserva (era o que o legado acabava gravando aqui).
    linha << campo_string(texto(titulo.sacador.presence || titulo.cedente), 45)
    linha << campo_numerico(titulo.sdocsacador.presence || "0", 14)
    linha << campo_string(texto(titulo.sendsacador) || " ", 45)
    linha << campo_numerico(limpa_numero(titulo.scepsacador.presence || "60000000"), 8)
    linha << campo_string(texto(titulo.scidsacador) || " ", 20)
    linha << campo_string(titulo.sufsacador || " ", 2)
    linha << "000001111122223"
    linha << campo_string(especie, 3)
    linha << campo_string(titulo.num_tit.to_s[0, 11], 11)
    linha << (emissao ? emissao.strftime("%d%m%Y") : " " * 8)
    linha << (titulo.dat_venc ? titulo.dat_venc.strftime("%d%m%Y") : " " * 8)
    linha << "001"
    linha << campo_moeda(titulo.valor, 14)
    linha << campo_moeda(titulo.valor, 14)
    linha << campo_string("FORTALEZA", 20)
    linha << " "
    linha << "N"
    linha << cont_dev.to_s
    linha << campo_string(texto(nome_devedor.to_s[0, 45]), 45)
    linha << (tipo_doc == "CGC" ? "001" : "002")
    linha << campo_numerico(cpf_cgc, 14)
    linha << ("0" * 11)
    if devedor
      linha << campo_string(texto(devedor.endereco.to_s.gsub(",", ".")), 45)
      linha << campo_numerico(devedor.cep.presence || "60000000", 8)
      linha << campo_string("FORTALEZA", 20)
      linha << "CE"
    end
    linha << campo_numerico(titulo.cartorio, 2)
    linha << campo_numerico(titulo.protocolo, 10)
    linha << " "
    linha << titulo.dat_rece.strftime("%d%m%Y")
    linha << campo_numerico(custas, 10)
    linha << " "
    linha << @dat_distribuicao.strftime("%d%m%Y")
    linha << "  "
    linha << campo_string(texto(bairro_dev), 20)
    linha << (" " * 58)
    linha << (titulo.sefeitofalencia == "Y" || titulo.sefeitofalencia.blank? ? " " : campo_string(titulo.sefeitofalencia, 1))
    linha << (" " * 22)
    linha << @dat_distribuicao.strftime("%d%m%Y")
    linha << campo_numerico(@sequencial, 4)
    linha
  end

  # --- Layout do SIAC (empresas fora de Fortaleza) ---------------------------

  def layout_siac?
    @empresa.present? && @empresa.scodmunicipio.to_s.strip != MUNICIPIO_FORTALEZA
  end

  def codigo_siac(cod_apr, apresentante)
    apresentante&.scodcompensacao.presence || cod_apr
  end

  # Portador nas linhas: o código com 3 posições se tiver até 3 caracteres e o apresentante
  # for banco; senão "000" (GeraHeader/GeraDetalhe/GeraTrailler do SIAC).
  def portador_siac(cod_apr, apresentante)
    codigo = codigo_siac(cod_apr, apresentante).to_s.strip
    return "000" unless codigo.length < 4 && apresentante&.tipo == "B"

    numerico?(codigo) ? campo_numerico(codigo, 3) : campo_string(codigo, 3)
  end

  # O código completo do apresentante, com 6 posições: no fim do header, de cada detalhe e do
  # trailer, e no nome do arquivo.
  def codigo6_siac(cod_apr, apresentante)
    codigo = codigo_siac(cod_apr, apresentante).to_s.strip
    numerico?(codigo) ? campo_numerico(codigo, 6) : campo_string("000#{codigo}", 6)
  end

  # Nome do portador = nome do apresentante; número da remessa e agência centralizadora vêm da
  # linha de header da remessa importada pelo app ou, para títulos convertidos do SIAC (que
  # não têm o header em tblremessas), do staging siac.tbltitulos.
  def dados_portador_siac(cod_apr, apresentante, chunk)
    no_remessa, agencia = remessa_e_agencia_siac(cod_apr, chunk)
    [ portador_siac(cod_apr, apresentante), campo_string(texto(apresentante&.nome.to_s[0, 40]), 40),
      no_remessa || "0000", agencia || " " ]
  end

  def remessa_e_agencia_siac(cod_apr, chunk)
    primeiro = chunk.first
    header = Remessa.where(codapr: cod_apr, snomearquivotexto: primeiro.snomearquivotexto.to_s.strip).order(:isql).first&.sregistro.to_s
    return [ campo(header, 62, 6), campo(header, 84, 6) ] if header.start_with?("0")

    staging_siac(primeiro)&.values_at("numeroremessa", "sagenciacentralizadora")
  end

  def staging_siac(titulo)
    conexao = ApplicationRecord.connection
    return nil unless conexao.table_exists?("siac.tbltitulos")

    conexao.select_one("SELECT numeroremessa, sagenciacentralizadora FROM siac.tbltitulos WHERE trim(icodigo) = #{conexao.quote(protocolo_cru(titulo))} LIMIT 1")
  end

  # O SIAC escreve o protocolo sem o prefixo de cartório e distribuidor (é o iCodigo dele).
  def protocolo_cru(titulo)
    protocolo = titulo.protocolo.to_s
    (titulo.cartorio.present? && protocolo.length == 10 ? protocolo[2..] : protocolo).sub(/\A0+(?=\d)/, "")
  end

  # D + código com 6 posições + ddmm + cartório + "." + aa + "1" (ex.: D00397104083.261).
  def nome_arquivo_siac(cod_apr:, apresentante:, protesto:, indice:)
    "D#{codigo6_siac(cod_apr, apresentante)}#{@dat_distribuicao.strftime('%d%m')}#{protesto.pro_id}." \
      "#{@dat_distribuicao.strftime('%y')}#{indice + 1}"
  end

  # Header: município da empresa (o de Fortaleza é forçado só lá), CNPJ e código do apresentante.
  def ajustar_header_siac(linha, cod_apr, apresentante)
    linha = linha.dup
    linha[92, 7] = campo_string(@empresa.scodmunicipio, 7)
    linha[576, 14] = campo_string(apresentante&.scnpj, 14)
    linha[590, 6] = codigo6_siac(cod_apr, apresentante)
    linha
  end

  # Detalhe e devedor solidário de título que veio de remessa: a linha original reaproveitada
  # pelo layout de Fortaleza, com o que o SIAC escreve diferente.
  def ajustar_detalhe_siac(linha, titulo, no_portador, apresentante)
    return linha unless layout_siac?

    linha = linha.dup
    linha[1, 3] = no_portador
    linha[447, 10] = campo_numerico(protocolo_cru(titulo), 10)
    linha[458, 8] = (titulo.dat_dist || @dat_distribuicao).strftime("%d%m%Y")
    linha[466, 10] = "0" * 10
    linha[476, 1] = " "
    linha[477, 8] = "0" * 8
    linha[485, 2] = "  "
    linha[507, 10] = campo_moeda(@empresa.cvalordistrib, 10)
    linha[577, 13] = " " * 13
    linha[590, 6] = codigo6_siac(titulo.cod_apr, apresentante)
    linha
  end

  # Título digitado (sem linha de remessa): montado campo a campo como o GeraDetalhe do SIAC,
  # com o que cad_titulos tem. Campos que só o SIAC guardava (agência/código do cedente, nosso
  # número, aceite, documento do devedor) ficam em branco.
  def linha_digitado_siac(titulo, no_portador, apresentante)
    @sequencial += 1
    devedor = Devedor.find_by(tipo_doc: titulo.tipo_doc, cpf_cgc: titulo.cpf_cgc)
    tipo_doc = { "CGC" => "001", "CPF" => "002" }.fetch(titulo.tipo_doc, "003")
    doc_sacador = numerico?(titulo.sdocsacador) ? campo_numerico(titulo.sdocsacador, 14) : "0" * 14
    cep_sacador = numerico?(titulo.scepsacador) ? campo_numerico(titulo.scepsacador, 8) : "0" * 8

    linha = +"1"
    linha << no_portador
    linha << (" " * 15)
    linha << campo_string(texto(titulo.cedente.to_s[0, 45]), 45)
    linha << campo_string(texto(titulo.sacador.to_s[0, 45]), 45)
    linha << doc_sacador
    linha << campo_string(texto(titulo.sendsacador), 45)
    linha << cep_sacador
    linha << campo_string(texto(titulo.scidsacador), 20)
    linha << campo_string(titulo.sufsacador, 2)
    linha << (" " * 15)
    linha << campo_string(especie_abrevia(titulo.tipo_tit), 3)
    linha << campo_string(titulo.num_tit.to_s[0, 11], 11)
    linha << (titulo.dat_emissao || titulo.dat_venc)&.strftime("%d%m%Y").to_s.ljust(8)
    linha << titulo.dat_venc&.strftime("%d%m%Y").to_s.ljust(8)
    linha << "001"
    linha << campo_moeda(titulo.valor, 14)
    linha << campo_moeda(titulo.valor, 14)
    linha << (" " * 20)
    linha << "  1"
    linha << campo_string(texto(titulo.devedor.to_s[0, 45]), 45)
    linha << tipo_doc
    linha << campo_numerico(titulo.cpf_cgc, 14)
    linha << (" " * 11)
    linha << campo_string(texto(titulo.senddevedor), 45)
    linha << campo_string(limpa_numero(titulo.scepdevedor.to_s), 8)
    linha << campo_string(texto(titulo.sciddevedor), 20)
    linha << campo_string(titulo.sufdevedor, 2)
    linha << campo_numerico(titulo.cartorio, 2)
    linha << campo_numerico(protocolo_cru(titulo), 10)
    linha << " "
    linha << (titulo.dat_dist || @dat_distribuicao).strftime("%d%m%Y")
    linha << ("0" * 10) << " " << ("0" * 8) << "  "
    linha << campo_string(texto(devedor&.sbairro), 20)
    linha << campo_moeda(@empresa.cvalordistrib, 10)
    linha << "000000" << ("0" * 10) << "00000" << ("0" * 15) << "000" << " " << (" " * 8)
    linha << (titulo.sefeitofalencia == "Y" || titulo.sefeitofalencia.blank? ? " " : campo_string(titulo.sefeitofalencia, 1))
    linha << " " << ("0" * 10) << (" " * 13)
    linha << codigo6_siac(titulo.cod_apr, apresentante)
    linha << campo_numerico(@sequencial, 4)
    linha
  end

  def custas_padrao
    @custas_padrao ||= formatar_numero_legado(CfgContador.find_by(id_co: 2)&.ps_titulo_digital)
  end

  # Ruby Float#to_s sempre mostra o "0.0" (ex: 0.0.to_s => "0.0"); VB6 (Str()/CStr() de um
  # Double) não mostra ".0" pra valores inteiros. Sem isso, campo_string(custas,10) gerava
  # "0.0       " em vez de "0         " — confirmado contra um arquivo real do sistema legado.
  def formatar_numero_legado(valor)
    return "0" if valor.nil?

    valor == valor.to_i ? valor.to_i.to_s : valor.to_s
  end

  def especie_abrevia(codigo)
    @especies[codigo] ||= TipoTit.find_by(codigo: codigo)&.abrevia.to_s.strip
  end

  # Leitor 1-based de posição fixa, mesma convenção de RemessaImporter#campo — aqui usado para
  # ESCREVER (relê um trecho de tblremessas.sregistro), por isso preenche com espaços à direita
  # se a linha original for mais curta do que o esperado.
  def campo(registro, posicao, tamanho)
    registro.to_s[posicao - 1, tamanho].to_s.ljust(tamanho)
  end

  # Porta de TrataString: alinha à esquerda e completa com espaços até `tamanho`.
  def campo_string(valor, tamanho)
    valor.to_s.strip.ljust(tamanho)[0, tamanho]
  end

  # Porta de TrataDuplo: extrai só os dígitos e completa com zeros à esquerda até `tamanho`.
  def campo_numerico(valor, tamanho)
    valor.to_s.gsub(/\D/, "").rjust(tamanho, "0")
  end

  # Porta de TrataMoeda: valor em centavos, dígitos só, zeros à esquerda até `tamanho`.
  def campo_moeda(valor, tamanho)
    ((valor.to_f * 100).round).to_s.gsub(/\D/, "").rjust(tamanho, "0")
  end

  def limpa_numero(valor)
    valor.to_s.gsub(/\D/, "")
  end

  # Transliteração pra ASCII, só usada em campos digitados direto no cadastro (não nas linhas
  # relidas de tblremessas.sregistro): sem isso, um acento vira um caractere multibyte em UTF-8
  # e o comprimento em BYTES da linha deixa de bater 600, mesmo com 600 caracteres.
  def texto(valor)
    return valor if valor.nil?

    I18n.transliterate(valor.to_s)
  end

  def troca_arroba_apostrofo(valor)
    valor.to_s.upcase.gsub("@", "'")
  end

  def numerico?(valor)
    valor.to_s.strip.match?(/\A\d+\z/)
  end

  def remove_acentos(valor)
    I18n.transliterate(valor.to_s)
  end
end
