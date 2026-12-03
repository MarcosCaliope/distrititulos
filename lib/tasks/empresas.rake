# Bases das empresas (shards de ApplicationRecord::SHARDS). Ver BaseEmpresa e
# docs/multiempresa.md.
namespace :empresas do
  desc "Cria a base de uma empresa nova a partir de db/schema.rb e copia os cadastros de referência de Fortaleza: SHARD=maracanau"
  task criar_base: :environment do
    BaseEmpresa.new(ENV.fetch("SHARD") { abort "Informe SHARD=..." }).criar
  rescue BaseEmpresa::Erro => e
    abort e.message
  end

  desc "Copia de Fortaleza os cadastros de referência que estiverem vazios na base da empresa: SHARD=maracanau"
  task copiar_referencias: :environment do
    BaseEmpresa.new(ENV.fetch("SHARD") { abort "Informe SHARD=..." }).copiar_referencias
  rescue BaseEmpresa::Erro => e
    abort e.message
  end
end
