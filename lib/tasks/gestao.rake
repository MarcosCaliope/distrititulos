namespace :gestao do
  desc "Cadastra na base de gestão as empresas de ApplicationRecord::SHARDS que ainda não existem (nome lido de cad_empresa)"
  task empresas: :environment do
    ApplicationRecord::SHARDS.each_key do |shard|
      if (empresa = Gestao::Empresa.find_by(shard: shard.to_s))
        puts "#{shard}: já cadastrada (#{empresa.nome})."
        next
      end

      nome = ApplicationRecord.connected_to(shard: shard) { Empresa.take&.snome.presence&.strip } || shard.to_s.titleize
      Gestao::Empresa.create!(shard: shard.to_s, nome: nome)
      puts "#{shard}: cadastrada como #{nome}."
    end
  end

  desc "Cria (ou promove) um usuário master: EMAIL=... SENHA=... [NOME=...]"
  task criar_master: :environment do
    email = ENV.fetch("EMAIL") { abort "Informe EMAIL=..." }
    senha = ENV.fetch("SENHA") { abort "Informe SENHA=..." }

    usuario = Usuario.find_or_initialize_by(email: email)
    usuario.assign_attributes(nome: ENV.fetch("NOME", usuario.nome.presence || email), password: senha,
                              password_confirmation: senha, master: true, ativo: true)
    usuario.save!
    puts "Master #{usuario.email} #{usuario.previously_new_record? ? 'criado' : 'atualizado'}."
  end
end
