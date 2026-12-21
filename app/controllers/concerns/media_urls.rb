# Endereços das fotos e vídeos com prazo (passo 4 de docs/plano-migracao-r2.md, no frontend).
#
# Em vez de url_for(anexo), que dá /rails/active_storage/blobs/redirect/… e nunca expira,
# a API devolve o endereço do serviço (blob.url), assinado e com prazo. Os endereços só são
# gerados por quem já verificou o acesso ao cavalo; quando o prazo acaba, a app pede-os de novo.
module MediaUrls
  PHOTO_URL_TTL = 10.minutes
  VIDEO_URL_TTL = 30.minutes

  def media_url(attachment)
    blob = attachment.blob
    blob.url(expires_in: blob.content_type.to_s.start_with?("video/") ? VIDEO_URL_TTL : PHOTO_URL_TTL)
  end

  # images/videos: listas de endereços, como antes (o frontend antigo continua a funcionar);
  # image_items/video_items: o mesmo com o id de cada anexo, para apagar sem comparar endereços
  def media_fields(horse, videos: true)
    fields = media_lists(:images, horse.images)
    videos ? fields.merge(media_lists(:videos, horse.videos)) : fields
  end

  # Cada endereço é gerado uma vez (é assinado com a hora), e usado nas duas listas
  def media_lists(name, attachments)
    items = attachments.map { |a| { id: a.id, url: media_url(a) } }
    { name => items.map { |i| i[:url] }, :"#{name.to_s.singularize}_items" => items }
  end

  def no_media_fields
    { images: [], image_items: [] }
  end
end
