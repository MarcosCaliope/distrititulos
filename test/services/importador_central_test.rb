require "test_helper"

# Simula a central com um schema `central_teste` dentro da própria base de
# teste: CentralLegadoRecord passa a enxergar esse schema primeiro. Os dados
# precisam estar gravados de fato (sem transação de teste), porque a origem e o
# destino usam conexões diferentes.
class ImportadorCentralTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    conexao.execute("DROP SCHEMA IF EXISTS central_teste CASCADE")
    conexao.execute("CREATE SCHEMA central_teste")
    conexao.execute("CREATE TABLE central_teste.tblferiados (LIKE public.tblferiados INCLUDING ALL)")
    conexao.execute(<<~SQL)
      INSERT INTO central_teste.tblferiados (dtferiado, sdescricao) VALUES
        ('2026-09-07', 'Independência'), ('2026-10-12', 'Nossa Senhora Aparecida'), ('2026-11-02', 'Finados')
    SQL
    conexao.execute("INSERT INTO tblferiados (dtferiado, sdescricao) VALUES ('2026-10-12', 'Editado no app')")

    CentralLegadoRecord.establish_connection(CentralLegadoRecord.configuracao.merge(schema_search_path: "central_teste"))
  end

  teardown do
    CentralLegadoRecord.establish_connection(CentralLegadoRecord.configuracao)
    conexao.execute("DELETE FROM tblferiados")
    conexao.execute("DROP SCHEMA IF EXISTS central_teste CASCADE")
  end

  test "insere só os registros que faltam e mantém os existentes como estão" do
    resumo = ImportadorCentral.new(tabela: "tblferiados").call

    assert_match "3 registro(s) lido(s)", resumo
    assert_match "2 inserido(s)", resumo
    assert_equal 3, Feriado.count
    assert_equal "Editado no app", Feriado.find(Date.new(2026, 10, 12)).sdescricao
    assert_equal "Finados", Feriado.find(Date.new(2026, 11, 2)).sdescricao
  end

  test "repetir a importação não insere nada de novo" do
    ImportadorCentral.new(tabela: "tblferiados").call
    resumo = ImportadorCentral.new(tabela: "tblferiados").call

    assert_match "0 inserido(s)", resumo
    assert_equal 3, Feriado.count
  end

  test "lista a tabela entre as disponíveis" do
    assert_includes ImportadorCentral.tabelas[:disponiveis].map { |t| t[:nome] }, "tblferiados"
  end

  test "a conexão com a central é somente leitura" do
    assert_raises(ActiveRecord::StatementInvalid) do
      CentralLegadoRecord.connection.execute("INSERT INTO central_teste.tblferiados (dtferiado) VALUES ('2026-12-25')")
    end
  end

  private

  def conexao
    ActiveRecord::Base.connection
  end
end
