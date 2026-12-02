# Empresas (cartórios) atendidas pelo app. Cada uma tem a sua própria base
# legada, escolhida pelo `shard` (ver ApplicationRecord::SHARDS).
class CreateEmpresas < ActiveRecord::Migration[8.0]
  def change
    create_table :empresas do |t|
      t.string :nome, null: false
      t.string :shard, null: false
      t.boolean :ativa, null: false, default: true
      t.timestamps
    end
    add_index :empresas, :shard, unique: true
  end
end
