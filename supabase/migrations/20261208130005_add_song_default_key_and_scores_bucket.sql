/*
# 곡 기본 코드 칼럼 추가 + 악보(MusicXML) 저장소 생성

1. 개요
   - songs 테이블에 기본 코드(Key) 칼럼을 추가하고, MusicXML 악보 파일을 저장할 공개 스토리지 버킷을 만듭니다.

2. 수정된 테이블
   - `songs`: `default_key` (text, 'C'~'B' 중 하나, 기본값 'C') 칼럼 추가 — 기존 데이터는 유지됩니다.

3. 스토리지
   - `scores` 공개 버킷 생성 (MusicXML/XML 악보 파일 저장용).
   - 인증된 관리자만 업로드/수정/삭제 가능, 읽기는 공개 URL로 가능.

4. 보안
   - storage.objects에 RLS 정책 추가: scores 버킷에 대해 관리자만 INSERT/UPDATE/DELETE.
   - 기존 데이터 손실 없음 (칼럼 추가만 수행).
*/

ALTER TABLE public.songs ADD COLUMN IF NOT EXISTS default_key text NOT NULL DEFAULT 'C';

INSERT INTO storage.buckets (id, name, public)
VALUES ('scores', 'scores', true)
ON CONFLICT (id) DO NOTHING;

DROP POLICY IF EXISTS "Admin can upload scores" ON storage.objects;
CREATE POLICY "Admin can upload scores"
ON storage.objects FOR INSERT
TO authenticated
WITH CHECK (bucket_id = 'scores' AND public.is_admin());

DROP POLICY IF EXISTS "Admin can update scores" ON storage.objects;
CREATE POLICY "Admin can update scores"
ON storage.objects FOR UPDATE
TO authenticated
USING (bucket_id = 'scores' AND public.is_admin());

DROP POLICY IF EXISTS "Admin can delete scores" ON storage.objects;
CREATE POLICY "Admin can delete scores"
ON storage.objects FOR DELETE
TO authenticated
USING (bucket_id = 'scores' AND public.is_admin());
