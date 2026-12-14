# TV Libre

Reproductor web de canales de TV y radio en abierto de España y del mundo.

**https://mixxl.github.io/tv-libre/**

- Canales de [TDTChannels](https://github.com/LaQuay/TDTChannels) e [iptv-org](https://github.com/iptv-org/iptv), unidos en una sola app.
- Programación (qué echan ahora y a continuación) y vista «Ahora en TV».
- Reproduce dentro de la app los canales en directo, los de YouTube y los de Twitch.
- Si una señal falla, prueba sola la siguiente.
- Favoritos, buscador, último canal recordado y listas M3U propias.
- Se actualiza sola cada 6 horas mediante GitHub Actions (`.github/workflows/actualizar.yml`).

Para regenerarla a mano: `python3 build/build.py RUTA_TDTCHANNELS RUTA_es.m3u [RUTA_TV.xml.gz]`.

## LibrePlayer (app para Mac)

Reproductor nativo para macOS 12 o posterior (Intel y Apple Silicon), con los mismos canales y programación, más archivos locales y enlaces de red.

**Descarga:** https://github.com/mixxl/tv-libre/releases/latest/download/LibrePlayer-Mac.zip

La primera vez: clic derecho sobre la app → Abrir → Abrir.
