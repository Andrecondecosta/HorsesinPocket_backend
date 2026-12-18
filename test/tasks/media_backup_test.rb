require "test_helper"
require "rake"
require "csv"

# A cópia de segurança descarrega cada blob, confirma o checksum e escreve o manifesto
class MediaBackupTaskTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("media:backup")
    @dir = Dir.mktmpdir("media-backup-test")
    @blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("conteudo de teste"), filename: "zefiro.jpg",
                                                   content_type: "image/jpeg")
  end

  teardown do
    Rake::Task["media:backup"].reenable
    FileUtils.rm_rf(@dir)
    ENV.delete("BACKUP_DIR")
  end

  test "copia o blob, confirma o checksum e escreve o manifesto" do
    ENV["BACKUP_DIR"] = @dir
    assert_output(/OK: \d+ ficheiros copiados e confirmados/) { Rake::Task["media:backup"].invoke }

    row = CSV.read(File.join(@dir, "manifest.csv"), headers: true).find { |r| r["blob_id"] == @blob.id.to_s }
    assert_equal "ok", row["estado"]
    assert_equal "conteudo de teste", File.binread(File.join(@dir, "ficheiros", row["ficheiro_local"]))
    assert_not_includes row["ficheiro_local"], "zefiro", "o nome local não deve usar o nome original"
  end

  test "um checksum diferente é assinalado e a tarefa termina com erro" do
    @blob.update_column(:checksum, "checksum-errado")
    ENV["BACKUP_DIR"] = @dir

    assert_raises(SystemExit) do
      assert_output(/checksum_diferente/) { Rake::Task["media:backup"].invoke }
    end
  end
end
