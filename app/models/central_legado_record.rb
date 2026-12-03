# Conexão somente leitura com a base legada `central` (a do VB6), da qual a base
# deste app (`distrititulos`) é uma cópia. Usada só pela importação de tabelas
# (ImportadorCentral), para trazer registros que entraram na central depois da
# cópia. Ver docs/importacao_tabelas.md.
#
# Usa o mesmo servidor/usuário da conexão principal, trocando só o nome da base
# (CENTRAL_LEGADO_DB_NAME, padrão "central"; em teste, a própria base de teste).
# Host, porta, usuário e senha podem ser sobrescritos por CENTRAL_LEGADO_DB_*.
# A sessão é aberta com default_transaction_read_only, então nada é gravado
# na central por esta conexão.
class CentralLegadoRecord < ActiveRecord::Base
  self.abstract_class = true

  def self.configuracao
    base = ActiveRecord::Base.connection_db_config.configuration_hash
    nome_padrao = Rails.env.test? ? base[:database] : "central"

    base.merge(
      database: ENV.fetch("CENTRAL_LEGADO_DB_NAME", nome_padrao),
      host: ENV.fetch("CENTRAL_LEGADO_DB_HOST", base[:host]),
      port: ENV.fetch("CENTRAL_LEGADO_DB_PORT", base[:port]),
      username: ENV.fetch("CENTRAL_LEGADO_DB_USER", base[:username]),
      password: ENV.fetch("CENTRAL_LEGADO_DB_PASSWORD", base[:password]),
      variables: (base[:variables] || {}).merge(default_transaction_read_only: "on")
    ).compact
  end

  establish_connection(configuracao)
end
