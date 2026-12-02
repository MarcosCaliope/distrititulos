# Usuários do app (Devise). Cada um trabalha numa empresa (empresa_id), em
# todas (todas_empresas) ou em qualquer uma como master. As rotas que pode
# abrir ficam em `permissoes` ("controller#action"), ou todas com acesso_total.
class CreateUsuarios < ActiveRecord::Migration[8.0]
  def change
    create_table :usuarios do |t|
      t.string :nome, null: false
      t.string :email, null: false, default: ""
      t.string :encrypted_password, null: false, default: ""
      t.datetime :remember_created_at

      t.references :empresa, foreign_key: true
      t.boolean :todas_empresas, null: false, default: false
      t.boolean :master, null: false, default: false
      t.boolean :acesso_total, null: false, default: false
      t.string :permissoes, array: true, null: false, default: []
      t.boolean :ativo, null: false, default: true

      t.timestamps
    end
    add_index :usuarios, :email, unique: true
  end
end
