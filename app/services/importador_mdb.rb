# Copia uma tabela de um .mdb do SIAC Distribuição, como está, para uma tabela
# de staging no schema `siac` desta base (ex.: tblTitulos -> siac.tbltitulos).
# Não converte nada para as tabelas do app: é o primeiro passo da integração,
# para conferir os dados antes. Ver docs/importacao_tabelas.md e
# docs/integracao_siac.md.
#
# Todas as colunas são gravadas como texto, com os nomes em minúsculas, mais
# `arquivo_origem` (o caminho do .mdb) e `importado_em`. Como as quatro bases do
# SIAC têm o mesmo schema, a mesma tabela de staging recebe todas: importar de
# novo um arquivo substitui só as linhas daquele arquivo. Colunas que uma base
# tem e outra não são acrescentadas na hora.
class ImportadorMdb
  SCHEMA = "siac".freeze
  INTERVALO_PROGRESSO = 5_000

  def initialize(caminho:, tabela:, progresso: nil)
    @leitor = LeitorMdb.new(caminho)
    @tabela = tabela.to_s
    @progresso = progresso
  end

  def self.nome_staging(tabela)
    "#{SCHEMA}.#{normalizar(tabela)}"
  end

  def self.normalizar(nome)
    limpo = I18n.transliterate(nome.to_s).downcase.gsub(/[^a-z0-9_]/, "_")
    limpo.match?(/\A[a-z_]/) ? limpo : "c_#{limpo}"
  end

  def call
    raise LeitorMdb::Erro, "Tabela #{@tabela.inspect} não existe em #{@leitor.caminho}." unless @leitor.tabelas.include?(@tabela)

    staging = self.class.nome_staging(@tabela)
    total = @leitor.contar(@tabela)
    informar("Copiando #{@tabela} de #{@leitor.caminho} para #{staging}#{total ? " (#{total} linhas)" : ''}.")

    linhas = 0
    @leitor.exportar(@tabela) do |cabecalho, registros|
      colunas = nomes_unicos(cabecalho)

      conexao.transaction do
        preparar_tabela(staging, colunas)
        conexao.execute("DELETE FROM #{staging} WHERE arquivo_origem = #{conexao.quote(@leitor.caminho)}")

        lista = (colunas + [ "arquivo_origem" ]).map { |c| conexao.quote_column_name(c) }.join(", ")
        pg = conexao.raw_connection
        pg.copy_data("COPY #{staging} (#{lista}) FROM STDIN WITH (FORMAT csv)") do
          registros.each do |registro|
            valores = registro.map { |v| para_win1252(v) } + [ @leitor.caminho ]
            # O COPY não converte os bytes: a linha precisa estar no
            # client_encoding da conexão, senão os acentos são gravados em dobro.
            pg.put_copy_data(CSV.generate_line(valores).encode(pg.internal_encoding))
            linhas += 1
            @progresso&.avanco(linhas, [ total.to_i, linhas ].max) if (linhas % INTERVALO_PROGRESSO).zero?
          end
        end
      end
    end

    @progresso&.avanco(linhas, linhas)
    resumo = "#{@tabela}: #{linhas} linha(s) copiada(s) de #{@leitor.caminho} para #{staging}."
    informar(resumo)
    resumo
  end

  private

  def conexao
    ApplicationRecord.connection
  end

  def nomes_unicos(cabecalho)
    vistos = Hash.new(0)
    cabecalho.map do |nome|
      base = self.class.normalizar(nome)
      base = "#{base}_mdb" if %w[arquivo_origem importado_em].include?(base)
      vistos[base] += 1
      vistos[base] > 1 ? "#{base}_#{vistos[base]}" : base
    end
  end

  def preparar_tabela(staging, colunas)
    conexao.execute("CREATE SCHEMA IF NOT EXISTS #{SCHEMA}")
    conexao.execute(<<~SQL)
      CREATE TABLE IF NOT EXISTS #{staging} (
        arquivo_origem text NOT NULL,
        importado_em timestamp NOT NULL DEFAULT now()
      )
    SQL

    existentes = conexao.columns(staging).map(&:name)
    (colunas - existentes).each do |coluna|
      conexao.execute("ALTER TABLE #{staging} ADD COLUMN #{conexao.quote_column_name(coluna)} text")
    end
  end

  # A base está em WIN1252: um caractere sem equivalente nesse encoding faria o
  # COPY inteiro falhar, então ele vira "?". NUL também não é aceito pelo Postgres.
  def para_win1252(valor)
    return valor if valor.nil?

    texto = valor.delete("\u0000")
    return texto if texto.ascii_only?

    texto.encode(Encoding::Windows_1252, invalid: :replace, undef: :replace, replace: "?").encode(Encoding::UTF_8)
  end

  def informar(mensagem)
    @progresso&.log(mensagem)
  end
end
