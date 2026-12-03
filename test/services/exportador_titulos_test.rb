require "test_helper"

# Exportação fora de Fortaleza: o layout que o SIAC gera para os cartórios.
class ExportadorTitulosTest < ActiveSupport::TestCase
  DISTRIBUICAO = Date.new(2026, 8, 4)

  setup do
    @pasta = Dir.mktmpdir
    na_maracanau do
      Protesto.create!(pro_id: "3", pro_cartorio: "OFICIO DE REGISTRO CIVIL", pro_email: "civil@teste.local", ativa_sc_titulos: true)
      Apresentante.create!(codigo: "2971", nome: "UBEASP", scnpj: "00000000000000", tipo: "B", scodcompensacao: "3971")
      Apresentante.create!(codigo: "3", nome: "BANCO HSBC S/A", scnpj: "01701201111924", tipo: "B", scodcompensacao: "399")
      TipoTit.create!(codigo: "95", abrevia: "CT")
    end
  end

  teardown { FileUtils.remove_entry(@pasta) }

  test "fora de Fortaleza, gera o arquivo no layout do SIAC" do
    na_maracanau do
      criar_empresa("2307650")
      criar_titulo_de_remessa("3100440200", cod_apr: "3971")
      resultado = ExportadorTitulos.new(dat_distribuicao: DISTRIBUICAO, modo: "apresentante", codigo_apresentante: "3971").call

      assert resultado.success?, resultado.errors.inspect
      arquivo = resultado.arquivos_gerados.sole
      assert_equal "D00397104083.261", arquivo.nome
      header, detalhe, trailer = linhas(arquivo)
      assert(linhas(arquivo).all? { |l| l.bytesize == 600 })

      # Código de 4 dígitos: o portador vai como "000" e o código completo no fim da linha.
      assert_equal "0000UBEASP", header[0, 10]
      assert_equal "001384", header[61, 6]
      assert_equal "2307650", header[92, 7]
      assert_equal "00000000000000003971", header[576, 20]
      assert_equal "1000", detalhe[0, 4]
      assert_equal "03", detalhe[445, 2]
      assert_equal "0000440200", detalhe[447, 10], "protocolo sem o prefixo de cartório e distribuidor"
      assert_equal "04082026", detalhe[458, 8]
      assert_equal "0000002277", detalhe[507, 10], "valor da distribuição da empresa"
      assert_equal "003971", detalhe[590, 6]
      assert_equal "9000UBEASP", trailer[0, 10]
      assert_equal "003971", trailer[590, 6]
    end
  end

  test "título digitado entra no arquivo do apresentante, montado a partir do título" do
    na_maracanau do
      criar_empresa("2307650")
      criar_titulo("3100000077", cod_apr: "399", status: "G")
      resultado = ExportadorTitulos.new(dat_distribuicao: DISTRIBUICAO, modo: "todos").call

      arquivo = resultado.arquivos_gerados.sole
      assert_equal "D00039904083.261", arquivo.nome
      _, detalhe, = linhas(arquivo)
      assert_equal 600, detalhe.bytesize
      assert_equal "1399", detalhe[0, 4], "banco com código de 3 dígitos mantém o portador"
      assert_equal "0000000077", detalhe[447, 10]
      assert_equal "FULANO DE TAL", detalhe[297, 45].strip
      assert_equal "000399", detalhe[590, 6]
    end
  end

  test "em Fortaleza, continua o layout de antes" do
    na_maracanau do
      criar_empresa("2304400")
      # Em Fortaleza, cod_apr é o código do apresentante, e o portador, o código de compensação.
      criar_titulo_de_remessa("3100440200", cod_apr: "3", arquivo: "B3990408.261")
      resultado = ExportadorTitulos.new(dat_distribuicao: DISTRIBUICAO, modo: "apresentante", codigo_apresentante: "3").call

      arquivo = resultado.arquivos_gerados.sole
      assert_equal "D3990408.2631", arquivo.nome
      header, detalhe, = linhas(arquivo)
      assert_equal "0399", header[0, 4]
      assert_equal "2304400", header[92, 7]
      assert_equal "3100440200", detalhe[447, 10]
    end
  end

  private

  def na_maracanau(&)
    ApplicationRecord.connected_to(shard: :maracanau, &)
  end

  def criar_empresa(municipio)
    Empresa.create!(emp_id: "1", snome: "CARTÓRIO DE TESTE", scidade: "MARACANAU", scodmunicipio: municipio,
                    spathdeposito: @pasta, cvalordistrib: 22.77)
  end

  def criar_titulo(protocolo, cod_apr:, status: " ", arquivo: "BTAB0408.261")
    Titulo.insert_all!([ { protocolo: protocolo, tipo_doc: "CPF", cpf_cgc: "191", tipo_tit: "95", num_tit: "639",
                           dat_rece: DISTRIBUICAO, dat_dist: DISTRIBUICAO, valor: 63, cartorio: "3", oficio: "1",
                           cod_apr: cod_apr, devedor: "FULANO DE TAL", status: status, snomearquivotexto: arquivo,
                           isql: 2, senddevedor: "RUA A 123", scepdevedor: "61900000", sciddevedor: "MARACANAU",
                           sufdevedor: "CE", dat_venc: Date.new(2026, 2, 13), dat_emissao: Date.new(2025, 11, 12) } ])
  end

  # Título vindo de remessa: a linha original (600 posições) em tblremessas, e o número da
  # remessa no staging, como nos títulos convertidos do SIAC.
  def criar_titulo_de_remessa(protocolo, cod_apr:, arquivo: "BTAB0408.261")
    criar_titulo(protocolo, cod_apr: cod_apr, arquivo: arquivo)
    registro = ("1000" + " " * 596).tap do |l|
      l[19, 6] = "UBEASP"
      l[297, 13] = "FULANO DE TAL"
      l[596, 4] = "0002"
    end
    Remessa.create!(codapr: cod_apr, snomearquivotexto: arquivo, isql: 2, sregistro: registro, datarem: DISTRIBUICAO)
    conexao = ApplicationRecord.connection
    conexao.execute("CREATE SCHEMA IF NOT EXISTS siac")
    conexao.execute("CREATE TABLE IF NOT EXISTS siac.tbltitulos (icodigo text, numeroremessa text, sagenciacentralizadora text)")
    conexao.execute("INSERT INTO siac.tbltitulos VALUES ('440200', '001384', '000000')")
  end

  def linhas(arquivo)
    File.binread(arquivo.caminho).split("\n")
  end
end
