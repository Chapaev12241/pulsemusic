package ru.musicpulse.app

import androidx.media3.common.*
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.*
import android.net.Uri
import org.json.*
import java.net.*
import kotlinx.coroutines.*

class Playback : MediaSessionService() {
    private lateinit var session: MediaSession
    override fun onCreate() {
        super.onCreate()
        val player = ExoPlayer.Builder(this)
            .setAudioAttributes(AudioAttributes.DEFAULT, true)
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_LOCAL).build()
        session = MediaSession.Builder(this, player).build()
    }
    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo) = session
    override fun onDestroy() {
        session.player.release()
        session.release()
        super.onDestroy()
    }
}
data class Track(val id:String,val title:String,val artist:String,val cover:String,val audio:String,val album:String,val video:String){
    val key = "$title $artist $album".lowercase().replace('ё','е')
    fun item() = MediaItem.Builder().setMediaId(id).setUri(audio)
        .setMediaMetadata(MediaMetadata.Builder().setTitle(title).setArtist(artist)
            .setArtworkUri(cover.takeIf { it.startsWith("https://") }?.let { Uri.parse(it) }).build()).build()
}
const val base="https://pulse-vibe-music.desyatnichenkoiosyf2.chatgpt.site"
fun JSONArray?.strings()=List(this?.length()?:0){ this!!.getString(it) }
fun JSONObject.tracks():List<Track>{
    val a=getJSONArray("tracks")
    return List(a.length()){i->
        val r=a.getJSONObject(i)
        Track(r.getString("id"),r.getString("title"),r.getString("artist"),r.optString("artwork"),r.getString("audio"),r.optString("album",""),r.optString("animatedArtwork",""))
    }
}
suspend fun request(path:String,token:String="",body:JSONObject?=null)=withContext(Dispatchers.IO){
    val c=URL("$base/api/$path").openConnection() as HttpURLConnection
    try {
        c.connectTimeout=12000
        c.readTimeout=30000
        c.instanceFollowRedirects=false
        if(token.isNotBlank()) c.setRequestProperty("Authorization","Bearer $token")
        if(body!=null){
            c.doOutput=true
            c.setRequestProperty("Content-Type","application/json")
            c.outputStream.use{it.write(body.toString().toByteArray())}
        }
        val ok=c.responseCode in 200..299
        val stream=if(ok)c.inputStream else c.errorStream
        val json=JSONObject(stream?.bufferedReader()?.use{it.readText()}?:"{}")
        if(!ok)error(json.optString("error","Ошибка подключения"))
        json
    } finally { c.disconnect() }
}
