# Faz um job rodar na base da empresa em que foi enfileirado. O shard atual de
# ApplicationRecord (o da requisição, ver ApplicationController#na_empresa) é
# guardado junto com os argumentos e o job roda dentro dele.
module EmpresaDoJob
  extend ActiveSupport::Concern

  included do
    attr_reader :shard

    around_perform do |job, bloco|
      ApplicationRecord.connected_to(shard: job.shard_para_rodar, &bloco)
    end
  end

  def initialize(*arguments)
    super
    @shard = ApplicationRecord.current_shard
  end
  ruby2_keywords(:initialize)

  def serialize
    super.merge("shard" => @shard.to_s)
  end

  def deserialize(dados)
    super
    @shard = dados["shard"].presence&.to_sym
  end

  def shard_para_rodar
    shard || ApplicationRecord.default_shard
  end
end
