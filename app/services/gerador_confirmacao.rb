# Gera o arquivo de confirmação de uma remessa importada (B... -> C...), que devolve ao banco a
# decisão de cada linha: aceita, com cartório e protocolo, ou rejeitada, com a irregularidade.
# Portado de frmExpArquivoConfirmacao.frm (o de Fortaleza e o do SIAC). Ver
# docs/confirmacao_remessas.md.
#
# Parte das linhas originais em tblremessas, e não de cad_titulos, para devolver também os
# títulos que a empresa não insere quando têm crítica (cad_empresa.binseretitulorejeitado).
class GeradorConfirmacao
  Result = Struct.new(:nome, :conteudo, :errors, keyword_init: true) do
    def success?
      errors.empty?
    end
  end

  def initialize(nome_arquivo:)
    @nome_arquivo = nome_arquivo.to_s.strip
    @empresa = Empresa.take
  end

  def call
    # O sistema legado grava o nome completado com espaços até 50 posições.
    nomes = [ @nome_arquivo, @nome_arquivo.ljust(50) ]
    remessas = Remessa.where(snomearquivotexto: nomes).order(:isql).to_a
    @titulos = Titulo.where(snomearquivotexto: nomes).index_by(&:isql)

    erros = validar(remessas)
    return Result.new(errors: erros) if erros.any?

    linhas = remessas.map { |remessa| linha_confirmada(remessa) }
    Result.new(nome: "C#{@nome_arquivo[1..]}", conteudo: linhas.map { |linha| "#{linha}\r\n" }.join, errors: [])
  end

  private

  def validar(remessas)
    return [ "Remessa #{@nome_arquivo} não encontrada." ] if remessas.empty?
    unless remessas.first.sregistro.to_s.start_with?("0") && remessas.last.sregistro.to_s.start_with?("9")
      return [ "A remessa não tem header e trailer gravados (títulos convertidos do SIAC); não dá para gerar a confirmação." ]
    end

    titulares = remessas.select { |remessa| titular?(remessa.sregistro) }
    sem_decisao = titulares.count { |remessa| @titulos[remessa.isql].nil? && remessa.icodirreg.to_i.zero? }
    a_distribuir = titulares.filter_map { |remessa| @titulos[remessa.isql] }.count { |titulo| !rejeitado?(titulo) && titulo.dat_dist.nil? }
    erros = []
    erros << "#{sem_decisao} título(s) da remessa não estão mais no banco." if sem_decisao.positive?
    erros << "#{a_distribuir} título(s) ainda não foram distribuídos. Distribua antes de gerar a confirmação." if a_distribuir.positive?
    erros
  end

  def titular?(registro)
    registro.to_s[0] == "1" && registro[296] == "1"
  end

  def rejeitado?(titulo)
    titulo.tipo_tit == "*" || %w[5 6].include?(titulo.stipoocorrencia)
  end

  def linha_confirmada(remessa)
    registro = I18n.transliterate(remessa.sregistro).ljust(600)[0, 600]
    case registro[0]
    when "0" then "#{registro[0, 52]}SDTBFOCRT#{registro[61..]}"
    when "1"
      # O devedor solidário repete a decisão do título principal, que vem antes dele.
      @decisao = decisao(remessa, registro) if titular?(registro)
      detalhe(registro, **@decisao)
    else registro
    end
  end

  def detalhe(registro, cartorio:, protocolo:, ocorrencia:, data_protocolo:, data_ocorrencia:, irregularidade:, custas:)
    [ registro[0, 445], cartorio, protocolo, ocorrencia, data_protocolo, "0" * 10, registro[476], data_ocorrencia,
      irregularidade, registro[487, 20], custas, registro[517, 40], " " * 8, registro[565, 35] ].join
  end

  def decisao(remessa, registro)
    titulo = @titulos[remessa.isql]
    return rejeicao("5", remessa.icodirreg) if titulo.nil?
    return rejeicao(titulo.stipoocorrencia.presence || "5", titulo.icodirregularidade) if rejeitado?(titulo)

    { cartorio: numero(titulo.cartorio, 2), protocolo: numero(fortaleza? ? titulo.protocolo : titulo.protocolo_sem_prefixo, 10),
      ocorrencia: " ", data_protocolo: data(fortaleza? ? titulo.dat_rece : titulo.dat_dist), data_ocorrencia: "0" * 8,
      irregularidade: "  ", custas: custas(titulo, registro[1, 3]) }
  end

  def rejeicao(ocorrencia, irregularidade)
    { cartorio: "00", protocolo: "0" * 10, ocorrencia: ocorrencia, data_protocolo: "0" * 8, data_ocorrencia: data(Date.current),
      irregularidade: numero(irregularidade, 2), custas: "0" * 10 }
  end

  # Custas da distribuição. Título com efeito de falência "P" ou "A" paga antecipado: a custa do
  # banco em Fortaleza, o valor da distribuição da empresa no SIAC. Nos demais, a custa padrão
  # de Fortaleza, ou zero no SIAC.
  def custas(titulo, portador)
    antecipada = %w[P A].include?(titulo.sefeitofalencia)
    valor =
      if fortaleza?
        antecipada ? Banco.find_by(codigo: portador)&.vcusta : CfgContador.find_by(id_co: 2)&.ps_titulo_digital
      elsif antecipada
        (@empresa.cvalordistrib.to_f * 100).round
      end
    numero(valor.is_a?(Float) && valor == valor.to_i ? valor.to_i : valor, 10)
  end

  def fortaleza?
    @empresa&.scodmunicipio.to_s.strip == ExportadorTitulos::MUNICIPIO_FORTALEZA
  end

  def numero(valor, tamanho)
    valor.to_s.gsub(/\D/, "").rjust(tamanho, "0")
  end

  def data(valor)
    valor.strftime("%d%m%Y")
  end
end
