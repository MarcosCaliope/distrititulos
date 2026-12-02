# Base dos models das tabelas legadas. Cada empresa tem a sua própria base
# (um shard); ApplicationController#na_empresa e os jobs (EmpresaDoJob) rodam
# dentro do shard da empresa. Fora disso (console, rake, testes) vale o
# primeiro shard, Fortaleza.
#
# Use ApplicationRecord.transaction/.connection, nunca ActiveRecord::Base:
# ActiveRecord::Base fica sempre na base primary, e uma transação aberta nele
# não cobriria o que os models gravam no shard da empresa.
class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  # Uma entrada por empresa: o nome do shard (Gestao::Empresa#shard) e a
  # configuração de config/database.yml que aponta para a base dela.
  SHARDS = {
    fortaleza: { writing: :primary, reading: :primary },
    maracanau: { writing: :maracanau, reading: :maracanau }
  }.freeze

  connects_to shards: SHARDS
end
