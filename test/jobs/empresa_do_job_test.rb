require "test_helper"

class EmpresaDoJobTest < ActiveSupport::TestCase
  class JobDeTeste < ApplicationJob
    def perform
      ApplicationRecord.current_shard
    end
  end

  test "guarda o shard em que foi enfileirado" do
    dados = ApplicationRecord.connected_to(shard: :fortaleza) { JobDeTeste.new.serialize }

    assert_equal "fortaleza", dados["shard"]
  end

  test "roda no shard guardado" do
    dados = JobDeTeste.new.serialize
    job = JobDeTeste.new
    job.deserialize(dados)

    assert_equal :fortaleza, job.perform_now
  end

  test "e-mails com deliver_later também levam a empresa" do
    assert_equal EmpresaMailDeliveryJob, ApplicationMailer.delivery_job
    assert_includes EmpresaMailDeliveryJob.ancestors, EmpresaDoJob
  end
end
