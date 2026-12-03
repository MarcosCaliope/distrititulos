# Converte o staging de uma base do SIAC Distribuição (tabelas siac.*, copiadas
# do .mdb pelo ImportadorMdb) para as tabelas do app, na base da empresa em
# que roda (shard atual). Segue o mapeamento de docs/integracao_siac.md; regras
# e decisões em docs/conversao_siac.md.
#
# Roda numa transação só: ou converte tudo, ou nada. Recusa a base de
# Fortaleza e uma base que já tenha títulos, a não ser com refazer: true, que
# antes apaga o que uma conversão anterior gravou nas tabelas convertidas.
class ConversaoSiac
  class Erro < StandardError; end

  LOTE = 5_000
  DISTRIBUIDOR = "1" # o SIAC tem um distribuidor só: a própria empresa
  # Tabelas que a conversão grava, na ordem em que são apagadas para refazer.
  CONVERTIDAS = %w[tbldevedorsolidario tblremessas cad_titulos cad_devedor cad_apresenta tbldistribuicao
                   cad_protesto cad_distribuidor cad_empresa].freeze
  DATA_VAZIA = "1899-12-30" # data "vazia" do Access
  # Valores que a conversão define e não vêm do Access: não tirar espaços
  # (o status " " é o que o RemessaImporter grava para título de arquivo).
  SEM_AJUSTE = %w[cad_titulos.status].freeze

  attr_reader :relatorio

  def initialize(arquivo:, refazer: false, saida: $stdout)
    @arquivo = arquivo.to_s
    @refazer = refazer
    @saida = saida
    @truncados = Hash.new(0)
    @relatorio = {}
  end

  def call
    validar!
    ApplicationRecord.transaction do
      apagar_conversao_anterior if @refazer
      converter_empresa
      converter_cartorios
      converter_naturezas
      converter_apresentantes
      converter_devedores
      converter_titulos
      converter_solidarios
      converter_distribuicao
      ajustar_seq_protocolo
    end
    @relatorio[:truncados] = @truncados.sort.to_h
    informar("Textos cortados no tamanho da coluna: #{@truncados.empty? ? 'nenhum' : @truncados.map { |k, v| "#{k} #{v}" }.join(', ')}.")
    conferir
    @relatorio
  end

  private

  def conexao
    ApplicationRecord.connection
  end

  def validar!
    raise Erro, "A conversão do SIAC não roda na base de Fortaleza." if ApplicationRecord.current_shard == ApplicationRecord.default_shard
    raise Erro, "Não há staging de #{@arquivo} nesta base: importe as tabelas do .mdb antes." unless staging?("tbltitulos")

    %w[tblempresa tblcartorios tblnaturezas tblapresentantes tbldevedores tbltitulos tbldevsolidarios tbldistribuicao].each do |tabela|
      raise Erro, "Falta siac.#{tabela} de #{@arquivo} no staging." unless staging?(tabela)
    end
    return if @refazer || conexao.select_value("SELECT count(*) FROM cad_titulos").to_i.zero?

    raise Erro, "Esta base já tem títulos. Para converter de novo, use refazer (apaga o que a conversão anterior gravou)."
  end

  def staging?(tabela)
    conexao.table_exists?("siac.#{tabela}") &&
      conexao.select_value("SELECT 1 FROM siac.#{tabela} WHERE arquivo_origem = #{conexao.quote(@arquivo)} LIMIT 1").present?
  end

  def staging(tabela, ordem: nil)
    sql = "SELECT * FROM siac.#{tabela} WHERE arquivo_origem = #{conexao.quote(@arquivo)}"
    sql += " ORDER BY #{ordem}" if ordem
    conexao.select_all(sql).to_a
  end

  def apagar_conversao_anterior
    CONVERTIDAS.each do |tabela|
      apagadas = conexao.delete("DELETE FROM #{tabela}")
      informar("#{tabela}: #{apagadas} linha(s) da conversão anterior apagada(s).")
    end
  end

  # --- Empresa, cartórios e naturezas ----------------------------------------

  def converter_empresa
    e = staging("tblempresa").first
    inserir("cad_empresa", [ {
      "emp_id" => "1", "snome" => e["snomeempresa"], "sfantasia" => e["sfantasia"], "sendereco" => e["sendereco"],
      "sbairro" => e["sbairro"], "scidade" => e["scidade"], "sestado" => e["sestado"], "scep" => e["scep"],
      "scnpj" => e["snocnpj"], "sfone" => e["sfone1"], "semail" => e["semail"], "sweb" => e["sweb"],
      "snomeresponsavel" => e["snomeresponsavel"], "scpfresponsavel" => e["snocpfresponsavel"],
      "snomesubstituto" => e["snomesubstituto"], "inooficio" => inteiro(e["inooficio"]), "stitulo" => e["stitulo"],
      "imodeloctd" => inteiro(e["imodeloctd"]), "snolivro" => e["slivro"], "ifolha" => inteiro(e["ifolha"]),
      "iqtdefolhas" => inteiro(e["iqtdefolhas"]), "iqtdetitulosporfolha" => inteiro(e["iqtdetitulosfolha"]),
      "scodmunicipio" => e["scodmunicipio"], "bselodigital" => booleano(e["bselodigital"]),
      "cvalordistrib" => e["cvalordistrib"]&.to_f,
      # iReorganizaTitulos = 1: o SIAC não insere o título que não passa nas críticas.
      "binseretitulorejeitado" => texto(e["ireorganizatitulos"]) != "1"
    } ])
    informar("cad_empresa: #{texto(e['snomeempresa'])} (município #{texto(e['scodmunicipio'])}).")
  end

  # Cartórios do município viram cad_protesto. O SIAC não tem e-mail, e
  # pro_email é obrigatório: fica vazio, para preencher antes de exportar.
  def converter_cartorios
    cartorios = staging("tblcartorios", ordem: "icodigo::int")
    inserir("cad_protesto", cartorios.map do |c|
      # Os cartórios do SIAC participam do sorteio, menos os eventuais (seventual = "S").
      { "pro_id" => texto(c["icodigo"]), "pro_cartorio" => c["snome"], "pro_oficial" => c["soficial"],
        "pro_fone" => c["sfone"], "pro_email" => "", "ativa_sc_titulos" => texto(c["seventual"]) != "S" }
    end)
    inserir("cad_distribuidor", [ { "dis_id" => DISTRIBUIDOR, "dis_cartorio" => staging("tblempresa").first["snomeempresa"],
                                    "participa_sorteio" => true } ])
    @relatorio[:cartorios_sem_email] = cartorios.map { |c| texto(c["snome"]) }
    informar("cad_protesto: #{cartorios.size} cartório(s), todos sem e-mail (preencher em Protestos antes de exportar). cad_distribuidor: 1.")
  end

  # Cada natureza do SIAC vira o código de cad_tipostit com a mesma sigla;
  # siglas que não existem são criadas, como faz o RemessaImporter.
  def converter_naturezas
    @tipo_tit = {}
    criadas = []
    existentes = conexao.select_rows("SELECT abrevia, codigo FROM cad_tipostit").to_h { |abrevia, codigo| [ abrevia.to_s.strip, codigo ] }
    proximo = existentes.values.select { |c| c.to_s.match?(/\A\d+\z/) }.map(&:to_i).max.to_i

    staging("tblnaturezas").each do |n|
      sigla = texto(n["sabreviacao"])
      next if sigla.blank?

      unless existentes.key?(sigla)
        proximo += 1
        inserir("cad_tipostit", [ { "codigo" => proximo.to_s, "abrevia" => sigla, "descricao" => n["sdescricao"] } ])
        existentes[sigla] = proximo.to_s
        criadas << sigla
      end
      @tipo_tit[texto(n["icodigo"])] = existentes[sigla]
    end
    @relatorio[:naturezas_criadas] = criadas
    informar("cad_tipostit: #{@tipo_tit.size} natureza(s) mapeada(s), #{criadas.size} sigla(s) criada(s)#{criadas.any? ? " (#{criadas.join(', ')})" : ''}.")
  end

  # --- Apresentantes e devedores ---------------------------------------------

  # O código de compensação do SIAC: sCodCompensacao quando preenchido (é o
  # usado na integração e pode ser alfanumérico), senão iCodCompensacao com
  # 3 dígitos. É o cod_apr dos títulos, porque a empresa não é Fortaleza.
  def codigo_compensacao(a)
    texto(a["scodcompensacao"]).presence || (inteiro(a["icodcompensacao"]).to_i.positive? ? inteiro(a["icodcompensacao"]).to_s.rjust(3, "0") : nil)
  end

  def converter_apresentantes
    @cod_apr = {}
    @nome_apr = {}
    linhas = staging("tblapresentantes", ordem: "icodigo::int").map do |a|
      codigo = texto(a["icodigo"])
      compensacao = codigo_compensacao(a)
      @cod_apr[codigo] = compensacao
      @nome_apr[codigo] = texto(a["snome"])
      {
        "codigo" => codigo, "nome" => a["snome"], "endereco" => a["sendereco"], "scnpj" => a["scnpj"], "scep" => a["scep"],
        "scidade" => a["scidade"], "sestado" => a["sestado"], "scontato" => a["scontato"], "sfone" => a["sfone"],
        "scodcompensacao" => compensacao, "tipo" => texto(a["sbanco"]) == "S" ? "B" : "E",
        "scustaantecipada" => a["spagacustaantecipada"], "bdistelet" => booleano(a["bdistelet"]),
        "bisentos" => booleano(a["bisentos"]), "bcenprot" => booleano(a["bcenprot"]),
        "bvalcda" => booleano(a["bvalcda"]),
        "bpermitedevedoroutrapraca" => texto(a["spermitedevedoroutrapraca"]) == "S"
      }
    end
    inserir("cad_apresenta", linhas)

    repetidos = linhas.map { |l| l["scodcompensacao"] }.compact.tally.select { |_, n| n > 1 }
    @relatorio[:compensacao_repetida] = repetidos
    informar("cad_apresenta: #{linhas.size} apresentante(s); #{repetidos.size} código(s) de compensação repetido(s) entre apresentantes.")
    recuperar_apresentantes_orfaos
  end

  # Códigos de apresentante usados nos títulos que não existem mais no SIAC:
  # um apresentante "recuperado" por código, com o nome mais frequente nos
  # títulos dele. O código de compensação fica "R<código>", para não colidir
  # com o de um apresentante real.
  def recuperar_apresentantes_orfaos
    orfaos = conexao.select_rows(<<~SQL)
      SELECT trim(icodapresentante), trim(snomeapresentante), count(*)
      FROM siac.tbltitulos
      WHERE arquivo_origem = #{conexao.quote(@arquivo)}
        AND trim(icodapresentante) NOT IN (SELECT trim(icodigo) FROM siac.tblapresentantes WHERE arquivo_origem = #{conexao.quote(@arquivo)})
      GROUP BY 1, 2
    SQL
    por_codigo = orfaos.group_by(&:first)
    linhas = por_codigo.map do |codigo, nomes|
      nome = nomes.reject { |_, n, _| n.blank? }.max_by(&:last)&.at(1) || "APRESENTANTE #{codigo} (RECUPERADO)"
      codigo = codigo.to_s
      @cod_apr[codigo] = "R#{codigo}"
      @nome_apr[codigo] = nome
      { "codigo" => "R#{codigo}", "nome" => nome, "scodcompensacao" => "R#{codigo}", "tipo" => "E" }
    end
    inserir("cad_apresenta", linhas)
    titulos = orfaos.sum(&:last)
    @relatorio[:apresentantes_recuperados] = linhas.size
    informar("cad_apresenta: #{linhas.size} apresentante(s) recuperado(s), usados por #{titulos} título(s).")
  end

  def tipo_documento(codigo, documento)
    case inteiro(codigo)
    when 1 then "CGC"
    when 2 then "CPF"
    when 3 then "CI"
    else documento.to_s.length > 11 ? "CGC" : "CPF"
    end
  end

  # Como Fortaleza grava: CPF/CNPJ numérico sem pontuação e sem zeros à esquerda;
  # CNPJ alfanumérico (formato novo) sem pontuação e em maiúsculas; RG como veio.
  def documento(tipo_doc, valor)
    bruto = texto(valor).to_s
    return bruto if tipo_doc == "CI"

    limpo = bruto.gsub(/[\s.\-\/]/, "").upcase
    return limpo unless limpo.match?(/\A\d+\z/)

    limpo.sub(/\A0+(?=\d)/, "")
  end

  def converter_devedores
    @devedor = {}
    unicos = {}
    staging("tbldevedores", ordem: "icodigo::int").each do |d|
      tipo = tipo_documento(d["icodtipodocumento"], texto(d["snumdocumento"]).to_s.gsub(/\D/, "").sub(/\A0+/, ""))
      doc = documento(tipo, d["snumdocumento"])
      @devedor[texto(d["icodigo"])] = { tipo: tipo, doc: doc, nome: texto(d["snome"]) }
      next if doc.blank?

      endereco = [ texto(d["sendereco"]), texto(d["scomplemento"]) ].compact_blank.join(" ")
      # Ordenado por icodigo: o cadastro mais recente do mesmo documento vence.
      unicos[[ tipo, doc ]] = { "tipo_doc" => tipo, "cpf_cgc" => doc, "nome" => d["snome"], "endereco" => endereco,
                                "sbairro" => d["sbairro"], "cep" => cep(d["scep"]), "obs" => d["sobservacoes"] }
    end
    @devedores_gravados = unicos
    inserir("cad_devedor", unicos.values)
    informar("cad_devedor: #{unicos.size} devedor(es) (de #{@devedor.size} cadastros do SIAC; repetidos pelo documento ficam com o mais recente).")
  end

  # --- Títulos e o que depende deles -----------------------------------------

  # Distribuído: <cartório><distribuidor><código com 8 dígitos>, como grava o
  # DistribuicaoTitulos. Sem cartório (nunca distribuído ou irregular): o código
  # cru, como o protocolo de um título pendente do app, para que a distribuição
  # e o desfazer tratem o título como os outros.
  def protocolo(icodigo, cartorio)
    return texto(icodigo) if cartorio == "0"

    "#{cartorio}#{DISTRIBUIDOR}#{texto(icodigo).rjust(8, '0')}"
  end

  def converter_titulos
    @protocolo = {}
    @remessas_vistas = Set.new
    @remessas = 0
    @remessas_repetidas = 0
    devedores_novos = {}
    total = 0
    ultimo = -1

    loop do
      lote = conexao.select_all(<<~SQL).to_a
        SELECT * FROM siac.tbltitulos
        WHERE arquivo_origem = #{conexao.quote(@arquivo)} AND icodigo::int > #{ultimo}
        ORDER BY icodigo::int LIMIT #{LOTE}
      SQL
      break if lote.empty?

      ultimo = inteiro(lote.last["icodigo"])
      remessas = []
      linhas = lote.map { |t| linha_titulo(t, devedores_novos, remessas) }
      inserir("cad_titulos", linhas)
      inserir("tblremessas", remessas)
      total += linhas.size
      informar("cad_titulos: #{total} título(s)...") if (total % 50_000).zero? || lote.size < LOTE
    end

    inserir("cad_devedor", devedores_novos.values)
    informar("cad_devedor: #{devedores_novos.size} devedor(es) que só existiam no título.")
    @relatorio[:titulos] = total
    @relatorio[:remessas] = @remessas
    @relatorio[:remessas_repetidas] = @remessas_repetidas
    informar("tblremessas: #{@remessas} linha(s); #{@remessas_repetidas} repetida(s) pela chave (arquivo, sequencial) descartada(s).")
  end

  def linha_titulo(t, devedores_novos, remessas)
    icodigo = texto(t["icodigo"])
    cartorio = inteiro(t["icodcartorio"]).to_i.to_s
    protocolo = protocolo(icodigo, cartorio)
    @protocolo[icodigo] = protocolo

    cadastro = @devedor[texto(t["icoddevedor"])]
    tipo = tipo_documento(t["icodtipodocumento"], texto(t["snumdocumento"]).to_s.gsub(/\D/, "").sub(/\A0+/, ""))
    doc = documento(tipo, t["snumdocumento"])
    tipo, doc = cadastro.values_at(:tipo, :doc) if doc.blank? && cadastro
    nome_devedor = texto(t["snomedevedor"]) || cadastro&.dig(:nome)
    if doc.present? && !@devedores_gravados.key?([ tipo, doc ])
      devedores_novos[[ tipo, doc ]] ||= { "tipo_doc" => tipo, "cpf_cgc" => doc, "nome" => nome_devedor,
                                           "endereco" => t["senderecodevedor"], "sbairro" => t["sbairro"], "cep" => cep(t["scep"]),
                                           "obs" => "inserido na conversão do SIAC" }
    end

    apresentante = texto(t["icodapresentante"]).to_s
    cod_apr = @cod_apr[apresentante]
    tipo_tit = @tipo_tit[texto(t["icodnatureza"])]
    tem_remessa = t["sregistro"].present?
    # Uma linha de tblremessas por título que veio de arquivo. Pares (arquivo,
    # sequencial) repetidos ferem a chave: fica o primeiro.
    if tem_remessa
      chave = [ cod_apr, texto(t["snomearquivotexto"]).to_s, inteiro(t["isqlarquivo"]).to_i ]
      if @remessas_vistas.add?(chave)
        remessas << { "codapr" => cod_apr, "snomearquivotexto" => t["snomearquivotexto"].to_s, "isql" => chave[2],
                      "datarem" => data(t["dtrecebimento"]), "icodirreg" => inteiro(t["icodirregularridade"]).to_i,
                      "tipo_tit" => tipo_tit, "sregistro" => t["sregistro"] }
        @remessas += 1
      else
        @remessas_repetidas += 1
      end
    end

    {
      "protocolo" => protocolo, "tipo_doc" => tipo, "cpf_cgc" => doc.to_s, "tipo_tit" => tipo_tit,
      "num_tit" => texto(t["snumtitulo"]).to_s, "dat_venc" => data(t["dtvencimento"]), "dat_rece" => data(t["dtrecebimento"]),
      "valor" => t["cvalor"].to_f, "dat_dist" => data(t["dtdistribuicao"]), "cartorio" => cartorio == "0" ? nil : cartorio,
      "oficio" => DISTRIBUIDOR, "cod_apr" => cod_apr, "nome_apr" => texto(t["snomeapresentante"]) || @nome_apr[apresentante],
      "devedor" => nome_devedor, "cedente" => t["scedente"], "sacador" => t["ssacador"],
      "senddevedor" => t["senderecodevedor"], "scepdevedor" => cep(t["scep"]), "sciddevedor" => t["scidade"], "sufdevedor" => t["sestado"],
      "sdocsacador" => t["sdocsacador"], "sendsacador" => t["sendsacador"], "scepsacador" => cep(t["scepsacador"]),
      "scidsacador" => t["scidadesacador"], "sufsacador" => t["sufsacador"], "dat_emissao" => data(t["dtemissao"]),
      "snomearquivotexto" => t["snomearquivotexto"], "isql" => inteiro(t["isqlarquivo"]),
      "icodirregularidade" => inteiro(t["icodirregularridade"]).to_i,
      "sefeitofalencia" => texto(t["sprotestomotivofalencia"]) || "Y",
      # Sem a linha da remessa, o título foi digitado no SIAC: avulso, como o
      # status "G" de Fortaleza (a exportação monta a linha a partir do título).
      "status" => tem_remessa ? " " : "G"
    }
  end

  def converter_solidarios
    unicos = {}
    sem_titulo = 0
    staging("tbldevsolidarios").each do |s|
      protocolo = @protocolo[texto(s["iprotocolo"])]
      next sem_titulo += 1 unless protocolo

      cadastro = @devedor[texto(s["icoddevedor"])]
      tipo = cadastro ? cadastro[:tipo] : tipo_documento(nil, texto(s["snumdocumento"]).to_s.gsub(/\D/, "").sub(/\A0+/, ""))
      doc = documento(tipo, s["snumdocumento"])
      next if doc.blank?

      unicos[[ tipo, doc, protocolo ]] ||= {
        "tipo_doc" => tipo, "cpf_cgc" => doc, "protocolo" => protocolo, "snumtitulo" => s["snumtitulo"],
        "snossonumero" => s["snossonumero"], "especie" => s["sespecietitulo"], "snomearquivotexto" => s["snomearquivotexto"],
        "isql" => inteiro(s["isql"]), "sregistro" => s["sregistro"]
      }
    end
    inserir("tbldevedorsolidario", unicos.values)
    @relatorio[:solidarios_sem_titulo] = sem_titulo
    informar("tbldevedorsolidario: #{unicos.size} devedor(es) solidário(s); #{sem_titulo} descartado(s) por apontar para título inexistente.")
  end

  def converter_distribuicao
    unicas = {}
    staging("tbldistribuicao").each do |d|
      chave = [ data(d["dtdistribuicao"]), inteiro(d["icodcartorio"]), inteiro(d["isequencial"]) ]
      unicas[chave] ||= {
        "dtdistribuicao" => chave[0], "icoddistr" => DISTRIBUIDOR.to_i, "icodcartorio" => chave[1], "isequencial" => chave[2],
        "climiteinferior" => d["climiteinferior"]&.to_f, "climitesuperior" => d["climitesuperior"]&.to_f,
        "iqtdetitulos" => inteiro(d["iqtdetitulos"]), "blivre" => booleano(d["blivre"])
      }
    end
    unicas.values.each_slice(LOTE) { |lote| inserir("tbldistribuicao", lote) }
    informar("tbldistribuicao: #{unicas.size} linha(s) da grade de sorteio (histórico).")
  end

  # Remessas importadas depois pelo app numeram a partir do maior código do SIAC.
  def ajustar_seq_protocolo
    maior = conexao.select_value("SELECT max(icodigo::int) FROM siac.tbltitulos WHERE arquivo_origem = #{conexao.quote(@arquivo)}").to_i
    conexao.select_value("SELECT setval('seq_protocolo', #{maior})")
    informar("seq_protocolo: ajustada para #{maior}.")
  end

  # Contagem e soma de valor por ano de recebimento, staging contra convertido.
  def conferir
    siac = conexao.select_rows(<<~SQL).to_h { |ano, n, soma| [ ano.to_i, [ n.to_i, soma.to_f.round(2) ] ] }
      SELECT substr(dtrecebimento, 1, 4), count(*), sum(cvalor::numeric)
      FROM siac.tbltitulos WHERE arquivo_origem = #{conexao.quote(@arquivo)} GROUP BY 1
    SQL
    app = conexao.select_rows("SELECT extract(year FROM dat_rece), count(*), sum(valor::numeric) FROM cad_titulos GROUP BY 1")
                 .to_h { |ano, n, soma| [ ano.to_i, [ n.to_i, soma.to_f.round(2) ] ] }
    diferencas = (siac.keys | app.keys).sort.reject { |ano| siac[ano] == app[ano] }.map { |ano| [ ano, siac[ano], app[ano] ] }
    @relatorio[:conferencia] = { anos: siac.size, diferencas: diferencas }
    informar(diferencas.empty? ? "Conferência: contagem e soma de valor por ano batem com o SIAC (#{siac.size} anos)." :
                                 "Conferência: diferenças por ano (ano, SIAC, app): #{diferencas.inspect}")
  end

  # --- Gravação e conversão de valores ---------------------------------------

  def inserir(tabela, linhas)
    return if linhas.empty?

    limites = limites_de(tabela)
    modelo = modelo_de(tabela)
    linhas.each_slice(LOTE) do |lote|
      # insert_all! gera um INSERT simples; o insert_all usaria ON CONFLICT,
      # que o Postgres 9.4 não tem.
      modelo.insert_all!(lote.map { |linha| ajustar(tabela, linha, limites) })
    end
  end

  def limites_de(tabela)
    (@limites ||= {})[tabela] ||= conexao.columns(tabela).select { |c| c.type == :string }.to_h { |c| [ c.name, c.limit ] }
  end

  def modelo_de(tabela)
    (@modelos ||= {})[tabela] ||= Class.new(ApplicationRecord) do
      self.table_name = tabela
      define_singleton_method(:name) { "ConversaoSiac::#{tabela.camelize}" }
    end
  end

  # Tira os espaços do Access e corta no tamanho da coluna, contando os cortes.
  def ajustar(tabela, linha, limites)
    linha.to_h do |coluna, valor|
      next [ coluna, valor ] unless limites.key?(coluna) && valor.is_a?(String)
      next [ coluna, valor ] if SEM_AJUSTE.include?("#{tabela}.#{coluna}")

      limpo = valor.strip
      limite = limites[coluna]
      if limite && limpo.length > limite
        @truncados["#{tabela}.#{coluna}"] += 1
        limpo = limpo[0, limite]
      end
      [ coluna, limpo ]
    end
  end

  def texto(valor)
    valor.to_s.strip.presence
  end

  def inteiro(valor)
    texto(valor)&.to_i
  end

  # O SIAC grava o CEP de vários jeitos ("61905-480", "61.901-410",
  # "619000000"): só os dígitos, até 8, como no arquivo de remessa.
  def cep(valor)
    texto(valor).to_s.gsub(/\D/, "")[0, 8].presence
  end

  def booleano(valor)
    %w[1 -1 true t S].include?(texto(valor))
  end

  def data(valor)
    dia = texto(valor).to_s[0, 10]
    return nil if dia.blank? || dia == DATA_VAZIA

    Date.iso8601(dia)
  rescue Date::Error
    nil
  end

  def informar(mensagem)
    @saida&.puts(mensagem)
  end
end
