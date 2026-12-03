# Conversão do staging do SIAC para as tabelas do app. Ver ConversaoSiac e
# docs/conversao_siac.md.
namespace :siac do
  desc "Converte o staging siac.* para as tabelas do app na base da empresa: SHARD=maracanau [ARQUIVO=caminho.mdb] [REFAZER=sim]"
  task converter: :environment do
    shard = ENV.fetch("SHARD") { abort "Informe SHARD=... (a empresa de destino)" }.to_sym
    abort "Shard #{shard} não está em ApplicationRecord::SHARDS." unless ApplicationRecord::SHARDS.key?(shard)

    arquivo = ENV["ARQUIVO"].presence || Gestao::Empresa.find_by(shard: shard.to_s)&.arquivo_mdb
    abort "Informe ARQUIVO=... (o .mdb cujo staging será convertido) ou cadastre o arquivo da empresa." if arquivo.blank?

    inicio = Time.current
    ApplicationRecord.connected_to(shard: shard) do
      ConversaoSiac.new(arquivo: arquivo, refazer: ENV["REFAZER"] == "sim").call
    end
    puts "Conversão concluída em #{(Time.current - inicio).round}s."
  rescue ConversaoSiac::Erro => e
    abort e.message
  end
end
