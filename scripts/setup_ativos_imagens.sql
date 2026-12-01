-- 1. Adiciona coluna imagem_url em public.ativos_cti
ALTER TABLE public.ativos_cti
ADD COLUMN IF NOT EXISTS imagem_url text;

-- 2. Atualiza a view public.lista_ativos_cti para expor imagem_url
CREATE OR REPLACE VIEW public.lista_ativos_cti AS
SELECT
  a.id_ativo,
  a.nome_ativo,
  a.sigla,
  a.rnp,
  t.id_tipo_ativo,
  t.nome_tipo AS tipo,
  m.id_municipio,
  m.nome_municipio AS municipio,
  m.semiarido,
  a.latitude,
  a.longitude,
  ti.id_territorio,
  ti.nome_territorio AS territorio_identidade,
  r.titulo_referencia,
  r.texto_referencia,
  r.url_referencia,
  a.id_instituicao,
  a.parceiro_local,
  i.nome_instituicao,
  i.sigla AS sigla_instituicao,
  i.ict_status,
  i.natureza_institucional AS natureza_instituicao,
  i.site_oficial,
  a.imagem_url
FROM public.ativos_cti a
  LEFT JOIN public.municipios m ON a.id_municipio = m.id_municipio
  LEFT JOIN public.tipo_ativos t ON a.id_tipo_ativo = t.id_tipo_ativo
  LEFT JOIN public.regiao_identidade ti ON m.id_territorio = ti.id_territorio
  LEFT JOIN public.referencias r ON a.id_referencia = r.id_referencia
  LEFT JOIN public.instituicoes i ON a.id_instituicao = i.id_instituicao;

-- 3. Cria bucket público no Supabase Storage para imagens dos ativos
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'ativos-imagens',
  'ativos-imagens',
  true,
  5242880,
  ARRAY['image/webp', 'image/jpeg', 'image/png']
)
ON CONFLICT (id) DO UPDATE SET public = true;

-- 4. Garante leitura pública dos arquivos do bucket ativos-imagens
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_policies
    WHERE schemaname = 'storage'
      AND tablename = 'objects'
      AND policyname = 'Leitura pública de ativos-imagens'
  ) THEN
    CREATE POLICY "Leitura pública de ativos-imagens"
      ON storage.objects
      FOR SELECT
      TO public
      USING (bucket_id = 'ativos-imagens');
  END IF;
END $$;
