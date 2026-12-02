# Importa uma tabela da base legada `central` (CentralLegadoRecord) para a base
# deste app, inserindo só os registros que ainda não existem aqui, pela chave
# primária. Nada que já existe na base do app é alterado, então a importação
# pode ser repetida. Ver docs/importacao_tabelas.md.
#
# Percorre a central pela chave primária em lotes (paginação por chave, não por
# OFFSET), confere quais chaves do lote já existem aqui e copia só as que faltam.
# Copia apenas as colunas que existem nas duas bases: colunas acrescentadas por
# este app (ex.: cad_apresenta.scodcompensacao) ficam com o default/NULL.
#
# Ao final, avança as sequences ligadas à tabela (default de coluna, mais
# seq_protocolo para cad_titulos) até o valor da central, para que números
# gerados depois por este app não repitam os já usados na central.
class ImportadorCentral
  class Erro < StandardError; end

  LOTE = 5_000

  # A central é a base do VB6 de Fortaleza: só a base de Fortaleza (o shard
  # padrão, que é uma cópia dela) recebe registros de lá.
  def self.disponivel?(shard = ApplicationRecord.current_shard)
    shard.to_sym == ApplicationRecord.default_shard
  end

  # Sequences usadas por código (nextval explícito), e não como default de coluna.
  SEQUENCES_POR_TABELA = { "cad_titulos" => %w[seq_protocolo] }.freeze

  # Tabelas das duas bases que podem ser importadas (precisam de chave primária)
  # e as que ficam de fora por não terem.
  def self.tabelas
    origem = CentralLegadoRecord.connection
    destino = ApplicationRecord.connection
    estimativas = origem.select_rows(<<~SQL).to_h
      SELECT c.relname, c.reltuples::bigint
      FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname = 'public' AND c.relkind = 'r'
    SQL

    comuns = (origem.tables & destino.tables).sort
    com_chave, sem_chave = comuns.partition { |t| destino.primary_keys(t).any? }
    {
      disponiveis: com_chave.map { |t| { nome: t, linhas: estimativas[t].to_i } },
      sem_chave: sem_chave
    }
  end

  def initialize(tabela:, progresso: nil)
    @tabela = tabela.to_s
    @progresso = progresso
    @lidos = 0
    @inseridos = 0
  end

  def call
    validar!

    colunas = origem.columns(@tabela).map(&:name) & destino.columns(@tabela).map(&:name)
    chave = destino.primary_keys(@tabela)
    total = estimativa
    informar("Importando #{@tabela} da central (~#{total} linhas). Chave: #{chave.join(', ')}.")
    ignoradas = destino.columns(@tabela).map(&:name) - colunas
    informar("Colunas que só existem nesta base ficam com o valor padrão: #{ignoradas.join(', ')}.") if ignoradas.any?

    ultima = nil
    loop do
      chaves = proximas_chaves(chave, ultima)
      break if chaves.empty?

      ultima = chaves.last
      faltando = chaves - chaves_existentes(chave, chaves)
      inserir(colunas, chave, faltando) if faltando.any?

      @lidos += chaves.size
      @inseridos += faltando.size
      @progresso&.avanco(@lidos, [ total, @lidos ].max)
      informar("#{@lidos} lidos, #{@inseridos} inseridos até agora.") if faltando.any?
    end

    sincronizar_sequences
    resumo = "#{@tabela}: #{@lidos} registro(s) lido(s) na central, #{@inseridos} inserido(s), " \
             "#{@lidos - @inseridos} já existiam e foram mantidos como estão."
    informar(resumo)
    resumo
  end

  private

  def origem
    CentralLegadoRecord.connection
  end

  def destino
    ApplicationRecord.connection
  end

  def validar!
    raise Erro, "A importação da central só vale para a base de Fortaleza (shard #{ApplicationRecord.default_shard}), não para #{ApplicationRecord.current_shard}." unless self.class.disponivel?
    raise Erro, "Tabela #{@tabela.inspect} não existe na central." unless origem.table_exists?(@tabela)
    raise Erro, "Tabela #{@tabela.inspect} não existe nesta base." unless destino.table_exists?(@tabela)
    raise Erro, "Tabela #{@tabela} não tem chave primária; não dá para saber o que já existe." if destino.primary_keys(@tabela).empty?
  end

  def estimativa
    origem.select_value("SELECT reltuples::bigint FROM pg_class WHERE oid = #{origem.quote(@tabela)}::regclass").to_i
  end

  def lista_colunas(conexao, colunas)
    colunas.map { |c| conexao.quote_column_name(c) }.join(", ")
  end

  def tupla(conexao, valores)
    "(#{valores.map { |v| conexao.quote(v) }.join(', ')})"
  end

  def proximas_chaves(chave, ultima)
    filtro = ultima ? "WHERE (#{lista_colunas(origem, chave)}) > #{tupla(origem, ultima)}" : ""
    origem.select_rows(<<~SQL)
      SELECT #{lista_colunas(origem, chave)} FROM #{origem.quote_table_name(@tabela)}
      #{filtro}
      ORDER BY #{lista_colunas(origem, chave)}
      LIMIT #{LOTE}
    SQL
  end

  def chaves_existentes(chave, chaves)
    destino.select_rows(<<~SQL)
      SELECT #{lista_colunas(destino, chave)} FROM #{destino.quote_table_name(@tabela)}
      WHERE (#{lista_colunas(destino, chave)}) IN (#{chaves.map { |k| tupla(destino, k) }.join(', ')})
    SQL
  end

  def inserir(colunas, chave, chaves)
    linhas = origem.select_rows(<<~SQL)
      SELECT #{lista_colunas(origem, colunas)} FROM #{origem.quote_table_name(@tabela)}
      WHERE (#{lista_colunas(origem, chave)}) IN (#{chaves.map { |k| tupla(origem, k) }.join(', ')})
    SQL

    destino.transaction do
      destino.execute(<<~SQL)
        INSERT INTO #{destino.quote_table_name(@tabela)} (#{lista_colunas(destino, colunas)})
        VALUES #{linhas.map { |l| tupla(destino, l) }.join(', ')}
      SQL
    end
  end

  def sincronizar_sequences
    nomes = destino.columns(@tabela).filter_map { |c| c.default_function.to_s[/nextval\('"?([\w.]+)"?'::regclass\)/, 1] }
    nomes += SEQUENCES_POR_TABELA.fetch(@tabela, [])

    nomes.uniq.each do |seq|
      next unless sequence_existe?(origem, seq) && sequence_existe?(destino, seq)

      valor_central = origem.select_value("SELECT last_value FROM #{origem.quote_table_name(seq)}").to_i
      valor_aqui = destino.select_value("SELECT last_value FROM #{destino.quote_table_name(seq)}").to_i
      next unless valor_central > valor_aqui

      destino.select_value("SELECT setval(#{destino.quote(seq)}, #{valor_central})")
      informar("Sequence #{seq} avançada de #{valor_aqui} para #{valor_central}, o valor da central.")
    end
  end

  def sequence_existe?(conexao, seq)
    conexao.select_value("SELECT 1 FROM pg_class WHERE relkind = 'S' AND relname = #{conexao.quote(seq)}").present?
  end

  def informar(mensagem)
    @progresso&.log(mensagem)
  end
end
