# Uma empresa (cartório) atendida pelo app, na base de gestão. Não confundir
# com ::Empresa, que é a linha única de cad_empresa dentro da base da empresa
# (endereço, CNPJ, SMTP...).
#
# O `shard` diz em qual base ficam os dados dela e precisa existir em
# ApplicationRecord::SHARDS.
module Gestao
  class Empresa < GestaoRecord
    self.table_name = "empresas"

    has_many :usuarios, class_name: "::Usuario", dependent: :restrict_with_error

    validates :nome, presence: true
    validates :shard, presence: true, uniqueness: true, inclusion: { in: ->(_) { ApplicationRecord::SHARDS.keys.map(&:to_s) } }

    scope :ativas, -> { where(ativa: true).order(:nome) }

    def shard_sym
      shard.to_sym
    end
  end
end
