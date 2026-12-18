require "test_helper"
require "rake"
require "csv"

# A cópia de segurança vai buscar o original de cada blob, confirma tamanho e checksum,
# escreve o manifesto e, nos que falham, diz a que cavalo e dono pertencem
class MediaBackupTaskTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("media:backup")
    @dir = Dir.mktmpdir("media-backup-test")
    ENV["BACKUP_DIR"] = @dir
    @owner = User.create!(first_name: "Andre", last_name: "Teste", email: "andre-#{SecureRandom.hex(3)}@example.test", password: "password123")
    @horse = @owner.horses.create!(name: "Zéfiro", age: 2015, height_cm: 1.6, gender: "Stallion", color: "Gray")
    @horse.images.attach(io: StringIO.new("conteudo de teste"), filename: "zefiro.jpg", content_type: "image/jpeg")
    @blob = @horse.images.first.blob
  end

  teardown do
    Rake::Task["media:backup"].reenable
    FileUtils.rm_rf(@dir)
    ENV.delete("BACKUP_DIR")
  end

  def manifest_row
    CSV.read(File.join(@dir, "manifest.csv"), headers: true).find { |r| r["blob_id"] == @blob.id.to_s }
  end

  def run_expecting_failure(pattern)
    assert_raises(SystemExit) do
      assert_output(pattern) { Rake::Task["media:backup"].invoke }
    end
  end

  test "copia o original, confirma o checksum e escreve o manifesto" do
    assert_output(/OK: \d+ ficheiros copiados e confirmados/) { Rake::Task["media:backup"].invoke }

    row = manifest_row
    assert_equal "ok", row["estado"]
    assert_equal "conteudo de teste", File.binread(File.join(@dir, "ficheiros", row["ficheiro_local"]))
    assert_not_includes row["ficheiro_local"], "zefiro", "o nome local não deve usar o nome original"
  end

  test "checksum diferente: assinalado, com o cavalo e o dono" do
    @blob.update_column(:checksum, "checksum-errado")
    run_expecting_failure(/checksum_diferente.*\n.*cavalo #{@horse.id} "Zéfiro" · Andre Teste/)
  end

  test "tamanho diferente: assinalado" do
    @blob.update_column(:byte_size, 9999)
    run_expecting_failure(/tamanho_diferente \(17 em vez de 9999\)/)
    assert_match(/Zéfiro/, manifest_row["anexos"])
  end

  test "ficheiro que já não existe: nao_existe, sem ficheiro local de 0 bytes" do
    @blob.service.delete(@blob.key)
    run_expecting_failure(/nao_existe/)

    assert_equal "", manifest_row["ficheiro_local"].to_s
    assert_empty Dir.children(File.join(@dir, "ficheiros"))
  end
end

# O teste de ligação ao R2 corre aqui contra o disco dos testes (sem rede): escreve, lê e apaga
class MediaR2CheckTaskTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("media:r2_check")
    ENV["R2_CHECK_SERVICE"] = "test"
  end

  teardown do
    Rake::Task["media:r2_check"].reenable
    ENV.delete("R2_CHECK_SERVICE")
  end

  test "escreve, lê e apaga o ficheiro de teste, sem tocar nos blobs" do
    assert_no_difference -> { ActiveStorage::Blob.count } do
      assert_output(/OK: ligação ao serviço test \(escrita com Content-MD5, leitura igual, apagado\)/) do
        Rake::Task["media:r2_check"].invoke
      end
    end
  end
end
