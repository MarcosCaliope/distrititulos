require "open3"
require "csv"

# Lê um arquivo Access (.mdb) do SIAC Distribuição pelo mdbtools (mdb-tables,
# mdb-count, mdb-export), sem driver Windows. Só lê: o mdbtools não grava nem
# cria o .ldb, então não disputa trava com o VB6.
#
# O arquivo precisa estar dentro de SIAC_DADOS_DIR (padrão /mnt/d/SIAC), para que
# o formulário não sirva para ler arquivos arbitrários do servidor.
# Ver docs/importacao_tabelas.md.
class LeitorMdb
  class Erro < StandardError; end

  FORMATO_DATA = "%Y-%m-%d %H:%M:%S".freeze

  def self.diretorio_permitido
    ENV.fetch("SIAC_DADOS_DIR", "/mnt/d/SIAC")
  end

  def self.caminho_padrao
    ENV.fetch("SIAC_MDB_PADRAO", "/mnt/d/SIAC/Distribuicao/Dados/distrititulos.mdb")
  end

  attr_reader :caminho

  def initialize(caminho)
    @caminho = validar(caminho)
  end

  def tabelas
    executar("mdb-tables", "-1", caminho).lines.map(&:strip).reject(&:empty?).sort
  end

  def contar(tabela)
    executar("mdb-count", caminho, tabela).strip.to_i
  rescue Erro
    nil
  end

  # Entrega o cabeçalho (nomes das colunas) e um CSV com as linhas, lidas aos
  # poucos da saída do mdb-export.
  def exportar(tabela)
    comando = [ "mdb-export", "-D", FORMATO_DATA, "-T", FORMATO_DATA, "-b", "strip", caminho, tabela ]
    Open3.popen3(*comando) do |stdin, stdout, stderr, espera|
      stdin.close
      stdout.set_encoding(Encoding::UTF_8)
      erros = Thread.new { stderr.read }
      csv = CSV.new(stdout)
      cabecalho = csv.shift || []
      yield cabecalho, csv
      stdout.read # descarta o que sobrar, se o bloco parar antes
      raise Erro, "mdb-export falhou: #{erros.value.strip}" unless espera.value.success?
    end
  rescue Errno::ENOENT
    raise Erro, mdbtools_ausente
  end

  private

  def validar(caminho)
    raise Erro, "Informe o caminho do arquivo .mdb." if caminho.blank?

    arquivo = Pathname(caminho.to_s.strip)
    raise Erro, "O arquivo precisa ter extensão .mdb." unless arquivo.extname.casecmp?(".mdb")
    raise Erro, "Arquivo não encontrado: #{arquivo}" unless arquivo.file?

    base = Pathname(self.class.diretorio_permitido)
    raise Erro, "O diretório permitido (SIAC_DADOS_DIR=#{base}) não existe." unless base.directory?

    real = arquivo.realpath.to_s
    raise Erro, "O arquivo precisa estar dentro de #{base.realpath}." unless real.start_with?("#{base.realpath}/")

    real
  end

  def executar(*comando)
    saida, erros, status = Open3.capture3(*comando)
    raise Erro, "#{comando.first} falhou: #{erros.strip}" unless status.success?

    saida.force_encoding(Encoding::UTF_8)
  rescue Errno::ENOENT
    raise Erro, mdbtools_ausente
  end

  def mdbtools_ausente
    "O mdbtools não está instalado neste servidor (sudo apt install mdbtools)."
  end
end
