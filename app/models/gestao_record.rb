# Base dos models da base de gestão (usuários e empresas), separada das bases
# legadas das empresas. Ver config/database.yml.
class GestaoRecord < ActiveRecord::Base
  self.abstract_class = true

  connects_to database: { writing: :gestao, reading: :gestao }
end
