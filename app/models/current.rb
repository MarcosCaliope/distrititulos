# Estado da requisição, preenchido por ApplicationController#definir_empresa:
# o usuário logado e a empresa (Gestao::Empresa) em cuja base a requisição roda.
class Current < ActiveSupport::CurrentAttributes
  attribute :usuario, :empresa
end
