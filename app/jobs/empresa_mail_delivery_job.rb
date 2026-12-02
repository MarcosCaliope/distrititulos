# Envio de e-mail com deliver_later na base da empresa que o enfileirou: o
# ExportacaoMailer lê o SMTP de cad_empresa, que é de cada empresa.
class EmpresaMailDeliveryJob < ActionMailer::MailDeliveryJob
  include EmpresaDoJob
end
