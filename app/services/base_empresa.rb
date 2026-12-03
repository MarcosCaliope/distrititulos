# Cria e prepara a base de uma empresa nova (um shard de
# ApplicationRecord::SHARDS que não é Fortaleza): cria a base, carrega
# db/schema.rb e copia de Fortaleza os cadastros de referência que o SIAC não
# tem. Usado por `bin/rails empresas:criar_base SHARD=...`. Ver
# docs/multiempresa.md.
class BaseEmpresa
  class Erro < StandardError; end

  # docs/integracao_siac.md, "Bases de destino".
  REFERENCIAS = %w[cad_tipodoc cad_especies cad_tipostit irregularidades tblferiados tblatos cad_faixas].freeze

  attr_reader :shard, :db_config

  def initialize(shard, saida: $stdout)
    @shard = shard.to_sym
    @saida = saida
    raise Erro, "Shard #{@shard} não está em ApplicationRecord::SHARDS." unless ApplicationRecord::SHARDS.key?(@shard)
    raise Erro, "#{@shard} é a base padrão (Fortaleza), que já existe." if @shard == ApplicationRecord.default_shard

    nome = ApplicationRecord::SHARDS.fetch(@shard).fetch(:writing).to_s
    @db_config = ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: nome) ||
                 raise(Erro, "Não há configuração #{nome} para #{Rails.env} em config/database.yml.")
  end

  def criar
    recusar_base_com_tabelas!
    informar("Criando #{db_config.database} (shard #{shard})...")
    ActiveRecord::Tasks::DatabaseTasks.create(config_de_criacao)
    carregar_schema
    copiar_referencias
  end

  # Copia só para as tabelas que estiverem vazias na base da empresa.
  def copiar_referencias
    REFERENCIAS.each do |tabela|
      colunas, linhas = ApplicationRecord.connected_to(shard: ApplicationRecord.default_shard) do
        resultado = ApplicationRecord.connection.select_all("SELECT * FROM #{tabela}")
        [ resultado.columns, resultado.rows ]
      end

      ApplicationRecord.connected_to(shard: shard) do
        conexao = ApplicationRecord.connection
        if conexao.select_value("SELECT count(*) FROM #{tabela}").to_i.positive?
          informar("#{tabela}: já tem dados, mantida como está.")
          next
        end

        # insert_all! gera um INSERT simples; o insert_all usaria ON CONFLICT,
        # que o Postgres 9.4 não tem.
        modelo_da(tabela).insert_all!(linhas.map { |linha| colunas.zip(linha).to_h }) if linhas.any?
        informar("#{tabela}: #{linhas.size} linha(s) copiada(s) de Fortaleza.")
      end
    end
  end

  private

  # O encoding da base nova vem de `encoding_da_base` (config/database.yml), e
  # não de `encoding`, que no Rails também define o client_encoding da conexão.
  def config_de_criacao
    encoding = db_config.configuration_hash[:encoding_da_base]
    return db_config unless encoding

    ActiveRecord::DatabaseConfigurations::HashConfig.new(db_config.env_name, db_config.name,
                                                         db_config.configuration_hash.merge(encoding: encoding))
  end

  def modelo_da(tabela)
    Class.new(ApplicationRecord) do
      self.table_name = tabela
      define_singleton_method(:name) { "BaseEmpresa::#{tabela.camelize}" }
    end
  end

  # load_schema recria as tabelas com force: :cascade: nunca numa base que já
  # tenha as tabelas do app.
  def recusar_base_com_tabelas!
    existe = ApplicationRecord.connected_to(shard: shard) { ApplicationRecord.connection.table_exists?("cad_titulos") }
    raise Erro, "A base #{db_config.database} já existe e tem as tabelas do app; nada foi feito." if existe
  rescue ActiveRecord::NoDatabaseError
    nil
  end

  # Mesmo caminho do db:schema:load:<nome> do Rails: a conexão de migração
  # aponta temporariamente para a base da empresa. Sem isso, o schema seria
  # carregado na conexão padrão, a base de Fortaleza.
  def carregar_schema
    ActiveRecord::Tasks::DatabaseTasks.with_temporary_pool_for_each(name: db_config.name) do |pool|
      atual = pool.with_connection(&:current_database)
      raise Erro, "Conexão na base #{atual}, esperada #{db_config.database}; schema não carregado." unless atual == db_config.database

      ActiveRecord::Tasks::DatabaseTasks.load_schema(pool.db_config, :ruby, Rails.root.join("db/schema.rb").to_s)
    end
    informar("Schema carregado de db/schema.rb.")
  end

  def informar(mensagem)
    @saida&.puts(mensagem)
  end
end
