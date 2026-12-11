-- A three-title catalog in the shape mdb-import produces.
CREATE TABLE titles(
  tconst          TEXT PRIMARY KEY,
  type            TEXT NOT NULL,
  primary_title   TEXT,
  original_title  TEXT,
  is_adult        INTEGER,
  start_year      INTEGER,
  end_year        INTEGER,
  runtime_minutes INTEGER,
  avg_rating      REAL,
  num_votes       INTEGER
);
CREATE TABLE genres(
  id   INTEGER PRIMARY KEY,
  name TEXT NOT NULL UNIQUE
);
CREATE TABLE genres_titles(
  genre_id INTEGER NOT NULL,
  title_id TEXT    NOT NULL
);
CREATE TABLE series_stats(
  parent_tconst TEXT PRIMARY KEY,
  seasons       INTEGER,
  episodes      INTEGER,
  episodes_per_season
);

INSERT INTO titles VALUES
  ('tt1111111', 'tvSeries', 'Severance',       'Severance',       0, 2022, 2025, NULL, 8.7, 200000),
  ('tt0032138', 'movie',    'His Girl Friday', 'His Girl Friday', 0, 1940, NULL, 92,   7.9,  50000),
  ('tt0087803', 'movie',    'The Thing',       'The Thing',       0, 1982, NULL, 109,  7.8, 120000),
  ('tt5555555', 'tvSeries', 'Mob Land',        'Mob Land',        0, 2022, 2024, NULL, 7.5, 90000);
INSERT INTO genres(name) VALUES ('Sci-Fi'), ('Drama'), ('Horror'), ('Comedy'), ('Romance'), ('Mystery'), ('Thriller'), ('Western'), ('Action');
INSERT INTO genres_titles VALUES
  (1, 'tt1111111'), (2, 'tt1111111'),
  (3, 'tt0087803'), (1, 'tt0087803'),
  (4, 'tt0032138'), (5, 'tt0032138');
INSERT INTO series_stats VALUES ('tt1111111', 2, 23, '{"1":11,"2":12}');
-- trailing season with 1 episode = announced, not finished (the 1-episode rule)
INSERT INTO series_stats VALUES ('tt5555555', 3, 21, '{"1":10,"2":10,"3":1}');
