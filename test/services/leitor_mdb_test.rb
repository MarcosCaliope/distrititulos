require "test_helper"

class LeitorMdbTest < ActiveSupport::TestCase
  setup do
    @dir = Dir.mktmpdir
    @anterior = ENV["SIAC_DADOS_DIR"]
    ENV["SIAC_DADOS_DIR"] = @dir
  end

  teardown do
    ENV["SIAC_DADOS_DIR"] = @anterior
    FileUtils.remove_entry(@dir)
  end

  test "aceita um .mdb dentro do diretório permitido" do
    caminho = File.join(@dir, "distrititulos.mdb")
    File.write(caminho, "")

    assert_equal File.realpath(caminho), LeitorMdb.new(caminho).caminho
  end

  test "recusa arquivo fora do diretório permitido" do
    Dir.mktmpdir do |outro|
      caminho = File.join(outro, "base.mdb")
      File.write(caminho, "")

      erro = assert_raises(LeitorMdb::Erro) { LeitorMdb.new(caminho) }
      assert_match "precisa estar dentro", erro.message
    end
  end

  test "recusa escapar do diretório com .." do
    Dir.mktmpdir do |outro|
      File.write(File.join(outro, "base.mdb"), "")
      caminho = File.join(@dir, "..", File.basename(outro), "base.mdb")

      assert_raises(LeitorMdb::Erro) { LeitorMdb.new(caminho) }
    end
  end

  test "recusa extensão diferente de .mdb" do
    caminho = File.join(@dir, "senhas.txt")
    File.write(caminho, "")

    erro = assert_raises(LeitorMdb::Erro) { LeitorMdb.new(caminho) }
    assert_match ".mdb", erro.message
  end

  test "recusa arquivo inexistente e caminho vazio" do
    assert_raises(LeitorMdb::Erro) { LeitorMdb.new(File.join(@dir, "nao_existe.mdb")) }
    assert_raises(LeitorMdb::Erro) { LeitorMdb.new("") }
  end

  test "nome da tabela de staging" do
    assert_equal "siac.tbltitulos", ImportadorMdb.nome_staging("tblTitulos")
    assert_equal "siac.erros_de_conversao", ImportadorMdb.nome_staging("Erros de conversão")
  end
end
