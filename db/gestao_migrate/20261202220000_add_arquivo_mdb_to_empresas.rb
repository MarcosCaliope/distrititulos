# Arquivo .mdb do SIAC de cada empresa, que a importação de tabelas já traz
# preenchido no formulário.
class AddArquivoMdbToEmpresas < ActiveRecord::Migration[8.0]
  def change
    add_column :empresas, :arquivo_mdb, :string
  end
end
