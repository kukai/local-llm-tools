# 計測と比較

ローカルの LLM、読み上げ、文字起こしを動かして測った結果と、それをもとに選んだものの記録です。使い方は[ルートの README](../README.md)にあります。

| 文書 | 内容 |
| --- | --- |
| [ask.md](ask.md) | Apple Foundation Models（`fm`）と Ollama の比較、会話の履歴の持ち方 |
| [speak.md](speak.md) | Irodori-TTS を PyTorch、C++、Core ML で動かした速さとメモリ、chibi-tts を JavaScriptCore で動かす方法 |
| [listen.md](listen.md) | SpeechAnalyzer の精度と速さ |

- どれも MacBook Air（M2、メモリ 16 GB）で測りました。日付は測った日です。OS やモデルの版が変われば、結果も変わります
- 多くは 1 回から数回だけの計測です。ほかの作業と同時に動かしていた計測もあるので、細かい差より大きさの違いを見てください
- 音質と訳の質は、作者が聞いて、読んで判断したものです
