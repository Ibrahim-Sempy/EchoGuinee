package org.echoguinee.echoguinee

import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Lecture à voix haute (synthèse vocale intégrée au téléphone) pour les personnes qui ne lisent pas :
 * utilisée seulement quand aucune consigne audio n'a encore été enregistrée dans leur langue.
 * Canal « echoguinee/tts » : speak(text, lang) → "done" | "stopped" | "unsupported" | "unavailable" | "error" ; stop().
 */
class MainActivity : FlutterActivity() {
    private var tts: TextToSpeech? = null
    private var ready = false
    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "echoguinee/tts").setMethodCallHandler { call, result ->
            when (call.method) {
                "speak" -> speak(call.argument<String>("text") ?: "", call.argument<String>("lang") ?: "fr-FR", result)
                "stop" -> {
                    tts?.stop()
                    finish("stopped")
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun finish(value: String) {
        val p = pending ?: return
        pending = null
        runOnUiThread { p.success(value) }
    }

    private fun speak(text: String, lang: String, result: MethodChannel.Result) {
        finish("stopped")
        val engine = tts
        if (engine != null && ready) return say(engine, text, lang, result)
        if (engine != null) return result.success("unavailable") // initialisation encore en cours
        tts = TextToSpeech(this) { status ->
            val e = tts
            if (status == TextToSpeech.SUCCESS && e != null) {
                ready = true
                e.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(id: String?) {}
                    override fun onDone(id: String?) = finish("done")
                    @Deprecated("API < 21")
                    override fun onError(id: String?) = finish("error")
                    override fun onError(id: String?, code: Int) = finish("error")
                    override fun onStop(id: String?, interrupted: Boolean) = finish("stopped")
                })
                say(e, text, lang, result)
            } else {
                tts = null
                runOnUiThread { result.success("unavailable") }
            }
        }
    }

    private fun say(engine: TextToSpeech, text: String, lang: String, result: MethodChannel.Result) {
        val r = engine.setLanguage(Locale.forLanguageTag(lang))
        if (r == TextToSpeech.LANG_MISSING_DATA || r == TextToSpeech.LANG_NOT_SUPPORTED) {
            runOnUiThread { result.success("unsupported") }
            return
        }
        engine.setSpeechRate(0.85f)
        pending = result
        if (engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "eg-guide") != TextToSpeech.SUCCESS) finish("error")
    }

    override fun onDestroy() {
        tts?.shutdown()
        tts = null
        super.onDestroy()
    }
}
