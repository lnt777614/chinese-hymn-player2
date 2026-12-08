/*
# 찬양 반주기 스키마 생성

1. 개요
   - 찬양 반주기 앱의 핵심 테이블 4개를 생성합니다: profiles(사용자 프로필/관리자 권한), songs(곡 목차), playlists(플레이리스트), playlist_songs(플레이리스트 항목).

2. 새 테이블
   - `profiles`: 사용자별 정보
     - `id` (uuid, auth.users와 1:1 연결)
     - `email` (text)
     - `display_name` (text, 표시 이름)
     - `role` (text, 'user' 또는 'admin' — 관리자만 곡을 업로드/수정/삭제 가능)
     - `created_at` (timestamp)
   - `categories`: 곡 분류 (정확히 5개: 찬양/예배, 경배와찬양, CCM, 복음성가, 특별곡)
     - `id`, `name`, `sort_order`, `created_at`
   - `songs`: 곡 목차
     - `id`, `title` (곡 제목), `first_lyric_line` (첫 줄 가사 — 알파벳/가라사대 순 정렬용), `category_id` (카테고리), `midi_url` (MIDI 파일 URL, 선택), `xml_url` (악보 XML URL, 선택), `uploaded_by` (업로드한 관리자), `created_at`
   - `playlists`: 사용자별 플레이리스트
     - `id`, `name`, `user_id` (소유자), `created_at`
   - `playlist_songs`: 플레이리스트에 담긴 곡
     - `id`, `playlist_id`, `song_id`, `position` (재생 순서)

3. 시드 데이터
   - categories에 5개 기본 카테고리를 삽입합니다 (멱등 처리).

4. 보안 (RLS + GRANT)
   - 모든 테이블 RLS 활성화.
   - profiles: 인증 사용자는 자기 프로필만 SELECT/UPDATE. INSERT는 트리거로 자동 생성되므로 별도 정책 없음.
   - categories: 인증 사용자 모두 읽기 가능 (공유 데이터).
   - songs: 인증 사용자 모두 읽기, 관리자만 INSERT/UPDATE/DELETE.
   - playlists / playlist_songs: 소유자 본인만 CRUD.
   - 권한은 authenticated 역할에만 부여 (로그인 필수 앱).

5. 참고
   - 신규 가입 시 자동으로 profiles 행이 생성되는 트리거(handle_new_user)를 포함합니다.
   - is_admin() 헬퍼 함수로 관리자 여부를 검사합니다.
*/

-- 사용자 가입 시 자동 프로필 생성 트리거
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.profiles (id, email, display_name)
  VALUES (
    NEW.id,
    COALESCE(NEW.email, ''),
    COALESCE(NEW.raw_user_meta_data ->> 'display_name', split_part(COALESCE(NEW.email, 'user'), '@', 1))
  );
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
AFTER INSERT ON auth.users
FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

CREATE TABLE IF NOT EXISTS public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email text NOT NULL DEFAULT '',
  display_name text NOT NULL DEFAULT '',
  role text NOT NULL DEFAULT 'user' CHECK (role IN ('user', 'admin')),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.categories (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL UNIQUE,
  sort_order int NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.songs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  first_lyric_line text NOT NULL DEFAULT '',
  category_id uuid REFERENCES public.categories(id) ON DELETE SET NULL,
  midi_url text,
  xml_url text,
  uploaded_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.playlists (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.playlist_songs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  playlist_id uuid NOT NULL REFERENCES public.playlists(id) ON DELETE CASCADE,
  song_id uuid NOT NULL REFERENCES public.songs(id) ON DELETE CASCADE,
  position int NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_songs_category ON public.songs(category_id);
CREATE INDEX IF NOT EXISTS idx_playlists_user ON public.playlists(user_id);
CREATE INDEX IF NOT EXISTS idx_playlist_songs_playlist ON public.playlist_songs(playlist_id);

-- 관리자 판별 헬퍼 (테이블 생성 이후 정의)
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
STABLE
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid() AND role = 'admin'
  );
$$;

-- 시드: 5개 기본 카테고리
INSERT INTO public.categories (name, sort_order) VALUES
  ('찬양/예배', 1),
  ('경배와찬양', 2),
  ('CCM', 3),
  ('복음성가', 4),
  ('특별곡', 5)
ON CONFLICT (name) DO NOTHING;

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.songs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.playlists ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.playlist_songs ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.profiles TO authenticated;
GRANT SELECT ON public.categories TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.songs TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.playlists TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.playlist_songs TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;

DROP POLICY IF EXISTS "Users can view own profile" ON public.profiles;
CREATE POLICY "Users can view own profile"
ON public.profiles FOR SELECT
TO authenticated
USING (auth.uid() = id);

DROP POLICY IF EXISTS "Users can update own profile" ON public.profiles;
CREATE POLICY "Users can update own profile"
ON public.profiles FOR UPDATE
TO authenticated
USING (auth.uid() = id)
WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "Authenticated can read categories" ON public.categories;
CREATE POLICY "Authenticated can read categories"
ON public.categories FOR SELECT
TO authenticated
USING (true);

DROP POLICY IF EXISTS "Authenticated can read songs" ON public.songs;
CREATE POLICY "Authenticated can read songs"
ON public.songs FOR SELECT
TO authenticated
USING (true);

DROP POLICY IF EXISTS "Admin can insert songs" ON public.songs;
CREATE POLICY "Admin can insert songs"
ON public.songs FOR INSERT
TO authenticated
WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Admin can update songs" ON public.songs;
CREATE POLICY "Admin can update songs"
ON public.songs FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Admin can delete songs" ON public.songs;
CREATE POLICY "Admin can delete songs"
ON public.songs FOR DELETE
TO authenticated
USING (public.is_admin());

DROP POLICY IF EXISTS "Users can view own playlists" ON public.playlists;
CREATE POLICY "Users can view own playlists"
ON public.playlists FOR SELECT
TO authenticated
USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can create own playlists" ON public.playlists;
CREATE POLICY "Users can create own playlists"
ON public.playlists FOR INSERT
TO authenticated
WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can update own playlists" ON public.playlists;
CREATE POLICY "Users can update own playlists"
ON public.playlists FOR UPDATE
TO authenticated
USING (auth.uid() = user_id)
WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can delete own playlists" ON public.playlists;
CREATE POLICY "Users can delete own playlists"
ON public.playlists FOR DELETE
TO authenticated
USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can view own playlist songs" ON public.playlist_songs;
CREATE POLICY "Users can view own playlist songs"
ON public.playlist_songs FOR SELECT
TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.playlists
    WHERE public.playlists.id = public.playlist_songs.playlist_id
    AND public.playlists.user_id = auth.uid()
  )
);

DROP POLICY IF EXISTS "Users can add own playlist songs" ON public.playlist_songs;
CREATE POLICY "Users can add own playlist songs"
ON public.playlist_songs FOR INSERT
TO authenticated
WITH CHECK (
  EXISTS (
    SELECT 1 FROM public.playlists
    WHERE public.playlists.id = public.playlist_songs.playlist_id
    AND public.playlists.user_id = auth.uid()
  )
);

DROP POLICY IF EXISTS "Users can remove own playlist songs" ON public.playlist_songs;
CREATE POLICY "Users can remove own playlist songs"
ON public.playlist_songs FOR DELETE
TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.playlists
    WHERE public.playlists.id = public.playlist_songs.playlist_id
    AND public.playlists.user_id = auth.uid()
  )
);
