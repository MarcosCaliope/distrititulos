require "test_helper"

# Remessa sintética (layout de 600 posições) importada na base de Maracanaú.
class RemessaImporterTest < ActiveSupport::TestCase
  ARQUIVO = "B3990112.261".freeze

  setup do
    na_maracanau do
      Apresentante.create!(codigo: "3", nome: "BANCO HSBC S/A", scodcompensacao: "399")
    end
  end

  test "fora de Fortaleza: praça da própria cidade, cod_apr pela compensação e CPF sem zeros à esquerda" do
    resultado = importar(cidade: "Maracanaú", municipio: "2307650")

    assert resultado.success?, resultado.log.last(3).inspect
    assert_equal 1, resultado.titulos_count
    assert_equal 0, resultado.titulos_rejeitados_count, resultado.log.grep(/Atenção/).inspect
    na_maracanau do
      titulo = Titulo.find_by!(snomearquivotexto: ARQUIVO)
      assert_equal "399", titulo.cod_apr
      assert_equal [ "CPF", "191" ], [ titulo.tipo_doc, titulo.cpf_cgc ]
      assert Devedor.exists?(tipo_doc: "CPF", cpf_cgc: "191")
      # A exportação acha a linha original pela chave (cod_apr, arquivo, sequencial) do título.
      assert_equal [ "399" ], Remessa.where(snomearquivotexto: ARQUIVO).distinct.pluck(:codapr)
      assert Remessa.exists?(codapr: titulo.cod_apr, snomearquivotexto: ARQUIVO, isql: titulo.isql)
    end
  end

  test "em Fortaleza: praça de outra cidade marca irregular e cod_apr é o código do apresentante" do
    resultado = importar(cidade: "Fortaleza", municipio: "2304400")

    assert resultado.success?
    assert_equal 1, resultado.titulos_rejeitados_count
    na_maracanau do
      titulo = Titulo.find_by!(snomearquivotexto: ARQUIVO)
      assert_equal [ "*", 15 ], [ titulo.tipo_tit, titulo.icodirregularidade ]
      assert_equal "3", titulo.cod_apr
      assert_equal [ "3" ], Remessa.where(snomearquivotexto: ARQUIVO).distinct.pluck(:codapr)
    end
  end

  test "fora de Fortaleza, remessa da CENPROT acha o apresentante pelo nome ou o cadastra" do
    resultado = importar(cidade: "Maracanaú", municipio: "2307650", portador: "TAB", nome: "FLIP TECNOLOGIA LTDA")

    assert resultado.success?, resultado.log.last(3).inspect
    na_maracanau do
      novo = Apresentante.find_by!(nome: "FLIP TECNOLOGIA LTDA")
      assert_equal [ "4", "1004", "B" ], [ novo.codigo, novo.scodcompensacao, novo.tipo ]
      assert novo.bcenprot
      assert_equal "1004", Titulo.find_by!(snomearquivotexto: ARQUIVO).cod_apr

      # Segunda remessa da mesma empresa: reaproveita o cadastro.
      RemessaImporter.new(filename: "BTAB0201.261", content: remessa(portador: "TAB", nome: "FLIP TECNOLOGIA LTDA")).call
      assert_equal 1, Apresentante.where(nome: "FLIP TECNOLOGIA LTDA").count
      assert_equal "1004", Titulo.find_by!(snomearquivotexto: "BTAB0201.261").cod_apr
    end
  end

  test "fora de Fortaleza, portador desconhecido é cadastrado com os dados do título" do
    resultado = importar(cidade: "Maracanaú", municipio: "2307650", portador: "748")

    assert resultado.success?, resultado.log.last(3).inspect
    na_maracanau do
      novo = Apresentante.find_by!(scodcompensacao: "748")
      assert_equal [ "CEDENTE LTDA", "11222333000181", "N" ], [ novo.nome, novo.scnpj, novo.scustaantecipada ]
      assert_equal "748", Titulo.find_by!(snomearquivotexto: ARQUIVO).cod_apr
    end
  end

  test "em Fortaleza, portador desconhecido recusa a remessa" do
    resultado = importar(cidade: "Fortaleza", municipio: "2304400", portador: "748")

    assert_not resultado.success?
    assert(resultado.log.any? { |l| l.include?("Apresentante/Banco não Cadastrado com o codigo= 748") })
    na_maracanau { assert_not Apresentante.exists?(scodcompensacao: "748") }
  end

  test "empresa que não insere título rejeitado: só a linha da remessa fica, com a irregularidade" do
    antes = na_maracanau { seq_protocolo }
    resultado = importar(cidade: "Caucaia", municipio: "2307650", insere_rejeitado: false, com_solidario: true)

    assert resultado.success?, resultado.log.last(3).inspect
    assert_equal [ 0, 0, 1 ], [ resultado.titulos_count, resultado.titulos_rejeitados_count, resultado.titulos_nao_inseridos_count ]
    na_maracanau do
      assert_equal [ 0, 0, 0 ], [ Titulo.count, DevedorSolidario.count, Devedor.count ]
      assert_equal antes, seq_protocolo, "não consome protocolo"
      # Título e solidário continuam em tblremessas, para a confirmação devolver os dois.
      linhas = Remessa.where(snomearquivotexto: ARQUIVO).order(:isql).pluck(:isql, :situacao, :icodirreg, :tipo_tit)
      assert_equal [ [ 2, "5", 15, "*" ], [ 3, "5", 15, "*" ] ], linhas[1, 2].map { |i, sit, irr, tt| [ i, sit&.strip, irr, tt&.strip ] }
    end
  end

  test "empresa que insere título rejeitado: ele entra como irregular, com o solidário" do
    resultado = importar(cidade: "Caucaia", municipio: "2307650", insere_rejeitado: true, com_solidario: true)

    assert_equal [ 1, 1, 0 ], [ resultado.titulos_count, resultado.titulos_rejeitados_count, resultado.titulos_nao_inseridos_count ]
    na_maracanau do
      titulo = Titulo.sole
      assert_equal "*", titulo.tipo_tit
      assert_equal [ titulo.protocolo ], DevedorSolidario.pluck(:protocolo)
    end
  end

  test "solidário com problema não derruba o título, em nenhuma empresa" do
    resultado = importar(cidade: "Maracanaú", municipio: "2304400", com_solidario: true, endereco_solidario: "RUA SEM NUMERO",
                         insere_rejeitado: false)

    assert_equal [ 1, 0, 0 ], [ resultado.titulos_count, resultado.titulos_rejeitados_count, resultado.titulos_nao_inseridos_count ]
    na_maracanau do
      assert_equal [ Titulo.sole.protocolo ], DevedorSolidario.pluck(:protocolo)
      assert_equal [ 0, 0 ], Remessa.where(snomearquivotexto: ARQUIVO, isql: [ 2, 3 ]).order(:isql).pluck(:icodirreg)
    end
  end

  test "rejeita título vencido há mais de 1 ano só quando a empresa pede, e nunca o à vista" do
    # A remessa de teste vence em 01/02/2026.
    { [ true, "01022026", "2027-02-02" ] => 50, [ true, "01022026", "2027-02-01" ] => 0,
      [ true, "99999999", "2027-06-01" ] => 0, [ false, "01022026", "2027-06-01" ] => 0 }.each do |(opcao, vencimento, hoje), irregularidade|
      na_maracanau do
        Titulo.delete_all
        Remessa.delete_all
        Empresa.delete_all
      end
      travel_to(Time.zone.parse("#{hoje} 12:00")) do
        importar(cidade: "Maracanaú", municipio: "2307650", vencimento: vencimento, rejeita_vencido: opcao)
      end
      assert_equal irregularidade, na_maracanau { Titulo.sole.icodirregularidade }, [ opcao, vencimento, hoje ].inspect
    end
  end

  test "apresentante isento aceita título vencido há mais de 1 ano" do
    na_maracanau { Apresentante.find("3").update!(bvalcda: true) }
    travel_to(Time.zone.local(2027, 6, 1, 12)) { importar(cidade: "Maracanaú", municipio: "2307650", rejeita_vencido: true) }

    assert_equal 0, na_maracanau { Titulo.sole.icodirregularidade }
  end

  test "endereço sem número precisa dizer que não tem número" do
    { "RUA A SN" => 0, "RUA A S/N" => 0, "RUA A S?N" => 0, "RUA A S N" => 0, "RUA A S.N." => 0, "RUA A, S. N. CENTRO" => 0,
      "Rua A Sem Numero" => 0, "RUA A" => 6, "RUA DAS NEVES" => 6, "RUA SEM NOME" => 6 }.each do |endereco, irregularidade|
      na_maracanau { [ Titulo, Remessa, Empresa ].each(&:delete_all) }
      importar(cidade: "Maracanaú", municipio: "2307650", endereco: endereco)
      assert_equal irregularidade, na_maracanau { Titulo.sole.icodirregularidade }, endereco
    end
  end

  private

  def seq_protocolo
    ApplicationRecord.connection.select_rows("SELECT last_value, is_called FROM seq_protocolo").first
  end

  def na_maracanau(&)
    ApplicationRecord.connected_to(shard: :maracanau, &)
  end

  def importar(cidade:, municipio:, portador: "399", nome: "BANCO HSBC S/A", insere_rejeitado: nil, com_solidario: false,
               endereco_solidario: "RUA B 456", vencimento: "01022026", rejeita_vencido: nil, endereco: "RUA A 123")
    na_maracanau do
      Empresa.create!(emp_id: "1", snome: "CARTÓRIO DE TESTE", scidade: cidade, scodmunicipio: municipio,
                      binseretitulorejeitado: insere_rejeitado, brejeitavencidoumano: rejeita_vencido)
      RemessaImporter.new(filename: ARQUIVO, content: remessa(portador: portador, nome: nome, com_solidario: com_solidario,
                                                                     endereco_solidario: endereco_solidario, vencimento: vencimento, endereco: endereco)).call
    end
  end

  def remessa(portador: "399", nome: "BANCO HSBC S/A", com_solidario: false, endereco_solidario: "RUA B 456", vencimento: "01022026",
              endereco: "RUA A 123")
    header = linha("0", portador, { 5 => nome, 72 => "0001", 76 => "0000", 80 => "0001", 597 => "0001" })
    titulo = linha("1", portador, {
      20 => "CEDENTE LTDA", 65 => "SACADOR LTDA", 110 => "11222333000181", 214 => "DM", 217 => "123",
      228 => "01012026", 236 => vencimento, 247 => "00000000010000", 275 => "MARACANAU", 297 => "1",
      298 => "FULANO DE TAL", 343 => "002", 346 => "00000000000191", 371 => endereco, 416 => "61900000",
      424 => "MARACANAU", 444 => "CE", 597 => "0002"
    })
    solidario = titulo.dup
    { 297 => "2", 298 => "BELTRANO DE TAL", 346 => "00052998224725", 371 => endereco_solidario.ljust(45), 597 => "0003" }.each { |posicao, valor| solidario[posicao - 1, valor.length] = valor }
    detalhes = com_solidario ? [ titulo, solidario ] : [ titulo ]
    # Somatório de segurança: transações + títulos + indicações + originais.
    trailer = linha("9", portador, { 53 => (detalhes.size + 2).to_s.rjust(5, "0"), 597 => (detalhes.size + 2).to_s.rjust(4, "0") })
    [ header, *detalhes, trailer ].join("\r\n") + "\r\n"
  end

  # Monta uma linha de 600 posições, com cada valor na sua posição (1-based).
  def linha(tipo, portador, campos)
    texto = " " * 600
    texto[0] = tipo
    texto[1, 3] = portador
    campos.each { |posicao, valor| texto[posicao - 1, valor.length] = valor }
    texto
  end
end
