require "test_helper"
require "active_storage/service/disk_service"

# A cópia para o R2 é testada com um disco temporário no lugar do R2
class MediaCopyTest < ActiveSupport::TestCase
  setup do
    @root = Dir.mktmpdir("r2-falso")
    @target = ActiveStorage::Service::DiskService.new(root: @root)
    @log = StringIO.new
    @blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("foto do zefiro"), filename: "z.jpg", content_type: "image/jpeg")
  end

  teardown { FileUtils.rm_rf(@root) }

  def run_copy(dry_run: false)
    MediaCopy.new(target: @target, dry_run: dry_run, log: @log).call(ActiveStorage::Blob.where(id: @blob.id)).first.estado
  end

  test "copia com a mesma chave e o mesmo conteúdo, sem mudar o blob" do
    assert_equal "copiado", run_copy
    assert_equal "foto do zefiro", @target.download(@blob.key)
    assert_equal "test", @blob.reload.service_name
  end

  test "pode correr-se de novo: o que já está certo é saltado" do
    run_copy
    assert_equal "ja_existe_ok", run_copy
  end

  test "no destino com conteúdo diferente: é substituído pelo original" do
    @target.upload(@blob.key, StringIO.new("outra coisa"))
    assert_equal "substituido", run_copy
    assert_equal "foto do zefiro", @target.download(@blob.key)
  end

  test "simulação: não copia nada" do
    assert_equal "seria_copiado", run_copy(dry_run: true)
    assert_not @target.exist?(@blob.key)
  end

  test "simulação confirma a origem: ficheiro que não existe dá nao_existe, como na cópia a sério" do
    @blob.service.delete(@blob.key)
    assert_match(/\Anao_existe/, run_copy(dry_run: true))
  end

  test "simulação confirma a origem: origem diferente do blob dá origem_diferente" do
    @blob.update_column(:checksum, Digest::MD5.base64digest("outra coisa"))
    assert_equal "origem_diferente (checksum)", run_copy(dry_run: true)
  end

  test "ficheiro que não existe na origem: nao_existe, e nada no destino" do
    @blob.service.delete(@blob.key)
    assert_match(/\Anao_existe/, run_copy)
    assert_not @target.exist?(@blob.key)
  end

  test "origem diferente do registado no blob: não copia" do
    @blob.update_column(:checksum, Digest::MD5.base64digest("outra coisa"))
    assert_equal "origem_diferente (checksum)", run_copy
    assert_not @target.exist?(@blob.key)
  end
end
