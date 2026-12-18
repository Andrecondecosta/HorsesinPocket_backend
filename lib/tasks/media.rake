# Tarefas de manutenção dos ficheiros (fotos, vídeos, raios-X) do Active Storage.
# Plano completo: docs/plano-migracao-r2.md no repositório do frontend.
namespace :media do
  desc "Cópia de segurança de todos os blobs para uma pasta local (BACKUP_DIR), com manifesto e verificação do checksum. Só lê."
  task backup: :environment do
    require "csv"
    require "digest"
    require "fileutils"

    dir = ENV["BACKUP_DIR"].presence ||
          Rails.root.join("tmp", "media-backup-#{Time.now.utc.strftime('%Y%m%d-%H%M%S')}").to_s
    files_dir = File.join(dir, "ficheiros")
    FileUtils.mkdir_p(files_dir)

    total = ActiveStorage::Blob.count
    problemas = []
    puts "Cópia de #{total} ficheiros para #{dir}"

    CSV.open(File.join(dir, "manifest.csv"), "w") do |csv|
      csv << %w[blob_id key service_name filename content_type byte_size checksum ficheiro_local estado]

      ActiveStorage::Blob.order(:id).find_each.with_index(1) do |blob, i|
        # O nome local usa a chave do blob (aleatória), nunca o nome original do ficheiro
        local_name = "#{blob.id}-#{blob.key}#{File.extname(blob.filename.to_s)}"
        local_path = File.join(files_dir, local_name)

        estado =
          begin
            File.binwrite(local_path, blob.download)
            if blob.checksum.blank?
              "sem_checksum"
            elsif Digest::MD5.file(local_path).base64digest == blob.checksum
              "ok"
            else
              "checksum_diferente"
            end
          rescue StandardError => e
            "erro: #{e.class}: #{e.message.to_s[0, 200]}"
          end

        problemas << "#{blob.id} (#{blob.filename}): #{estado}" unless estado == "ok"
        csv << [blob.id, blob.key, blob.service_name, blob.filename.to_s, blob.content_type,
                blob.byte_size, blob.checksum, local_name, estado]
        puts "[#{i}/#{total}] blob #{blob.id}: #{estado}"
      end
    end

    puts
    puts "Manifesto: #{File.join(dir, 'manifest.csv')}"
    if problemas.empty?
      puts "OK: #{total} ficheiros copiados e confirmados."
    else
      puts "ATENÇÃO: #{problemas.size} de #{total} com problemas:"
      problemas.each { |p| puts "  - #{p}" }
      exit 1
    end
  end
end
