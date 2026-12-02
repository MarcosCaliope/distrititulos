# Roda a importação de uma tabela (da central ou de um .mdb do SIAC) em segundo
# plano, para que ImportacaoTabelasController#create redirecione na hora para a
# página de progresso (ImportacaoTabelaProgress).
class ImportacaoTabelaJob < ApplicationJob
  queue_as :default

  def perform(id, origem, tabela, caminho = nil)
    progresso = ImportacaoTabelaProgress.new(id)
    empresa = Gestao::Empresa.find_by(shard: shard_para_rodar.to_s)&.nome || shard_para_rodar
    progresso.start(origem == "mdb" ? "#{tabela} de #{caminho} para #{empresa}" : "#{tabela} da central para #{empresa}")

    resumo =
      if origem == "mdb"
        ImportadorMdb.new(caminho: caminho, tabela: tabela, progresso: progresso).call
      else
        ImportadorCentral.new(tabela: tabela, progresso: progresso).call
      end

    progresso.finish(sucesso: true, resumo: resumo)
  rescue StandardError => e
    progresso&.log("Erro: #{e.message}")
    progresso&.finish(sucesso: false, resumo: e.message)
    raise
  end
end
