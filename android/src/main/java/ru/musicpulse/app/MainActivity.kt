package ru.musicpulse.app

import android.os.*
import android.content.*
import android.hardware.*
import androidx.activity.*
import androidx.activity.compose.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.platform.LocalContext
import androidx.media3.exoplayer.ExoPlayer
import android.view.TextureView
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.media3.common.*
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.*
import coil.compose.AsyncImage
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.*
import org.json.*

private val lilac=Color(0xFFB8AAFF)
private val panel=Color(0xFF242429)
private val ink=Color(0xFF101012)
private val muted=Color(0xFFB6B4BF)
class MainActivity:ComponentActivity(),SensorEventListener {
    private val sensors by lazy {getSystemService(SensorManager::class.java)}
    private var first=0L
    private var last=-2000L
    private var armed=true
    private var shake:(()->Unit)?=null
    private val prefs by lazy {getSharedPreferences("pulse",MODE_PRIVATE)}
    private val controller by lazy {MediaController.Builder(this, SessionToken(this,ComponentName(this,Playback::class.java))).buildAsync()}
    override fun onCreate(state:Bundle?){
        super.onCreate(state)
        enableEdgeToEdge()
        var player by mutableStateOf<MediaController?>(null)
        controller.addListener({ if(!isDestroyed)player=controller.get() },androidx.core.content.ContextCompat.getMainExecutor(this))
        setContent { MaterialTheme(colorScheme=darkColorScheme(primary=lilac,background=ink,surface=ink)) {
            Surface(Modifier.fillMaxSize()){player?.let { Pulse(it) }?:Box(contentAlignment=Alignment.Center){CircularProgressIndicator()}}
        }}
    }
    override fun onDestroy(){MediaController.releaseFuture(controller);super.onDestroy()}
    override fun onResume(){super.onResume();listen()}
    private fun listen(){
        sensors.unregisterListener(this)
        if(prefs.getBoolean("shake",true)) sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)?.let{
            sensors.registerListener(this,it,33000)
        }
    }
    override fun onPause(){sensors.unregisterListener(this);first=0;super.onPause()}
    override fun onAccuracyChanged(s:Sensor?,a:Int){}
    override fun onSensorChanged(e:SensorEvent){
        val (x,y,z)=e.values
        val power=x*x+y*y+z*z
        if(power<210)armed=true
        val now=e.timestamp/1000000
        if(!armed||power<535||now-last<1300)return
        armed=false
        if(first!=0L&&now-first in 180L..1100L){
            last=now;first=0;shake?.invoke()
        }else first=now
    }

    @OptIn(ExperimentalLayoutApi::class)
    @Composable fun Pulse(p:MediaController){
        val scope=rememberCoroutineScope()
        var token by remember{mutableStateOf(prefs.getString("token","").orEmpty())}
        var tracks by remember{mutableStateOf(emptyList<Track>())}
        val index=remember(tracks){tracks.associateBy{it.id}}
        var saved by remember{mutableStateOf(JSONObject())}
        var tab by remember{mutableIntStateOf(0)}
        var current by remember{mutableStateOf(p.currentMediaItem?.mediaId)}
        var playing by remember{mutableStateOf(p.isPlaying)}
        var latest by remember { mutableStateOf<List<Track>>(emptyList()) }
        var expanded by remember{mutableStateOf(false)}
        var query by remember{mutableStateOf("")}
        var chosen by remember{mutableStateOf<String?>(null)}
        var login by remember{mutableStateOf(false)}
        var refresh by remember{mutableIntStateOf(0)}
        var shaking by remember{mutableStateOf(prefs.getBoolean("shake",true))}
        var flash by remember{mutableIntStateOf(0)}
        val snack=remember{SnackbarHostState()}
        val lock=remember{Mutex()}
        fun message(text:String){scope.launch{snack.showSnackbar(text)}}
        fun change(op:JSONObject){
            if(token.isEmpty()){login=true;return}
            val session=token
            scope.launch{lock.withLock{
                try{
                    val state=request("state",session,JSONObject().put("op",op))
                    if(session==token)saved=state
                }catch(e:Exception){message("Не удалось сохранить")}
            }}
        }
        LaunchedEffect(token,refresh){
            try{
                val catalog=withContext(Dispatchers.IO){request("catalog").tracks()}
                latest=catalog.take(15)
                tracks=catalog
                if(token.isNotEmpty()){
                    saved=request("state",token)
                    tracks=withContext(Dispatchers.IO){(catalog+request("music",token).tracks()).distinctBy{it.id}}
                }
            }catch(e:CancellationException){throw e}
            catch(e:Exception){message(e.message?:"Проверь подключение")}
        }
        DisposableEffect(p,token){
            val listener=object: Player.Listener{
                override fun onIsPlayingChanged(value:Boolean){playing=value}
                override fun onMediaItemTransition(item:MediaItem?,reason:Int){
                    current=item?.mediaId
                    if(item!=null&&token.isNotEmpty()) change(JSONObject().put("type","history").put("id",item.mediaId))
                }
                override fun onPlayerError(error:PlaybackException){message("Ошибка воспроизведения. Обнови каталог.")}
            }
            p.addListener(listener)
            onDispose{p.removeListener(listener)}
        }
        fun play(list:List<Track>,at:Int=0){
            if(list.isEmpty())return
            // Keep Binder transactions small even with thousands of songs.
            val queue=List(minOf(100,list.size)){list[(it+at)%list.size].item()}
            p.setMediaItems(queue);p.prepare();p.play()
        }
        fun mix(){
            if(tracks.size<2)return
            flash++
            getSystemService(Vibrator::class.java).vibrate(VibrationEffect.createWaveform(longArrayOf(0,28,58,18,80,12), intArrayOf(0,170,0,100,0,55),-1))
            scope.launch{
                val pool=tracks
                val skip=current
                val q=withContext(Dispatchers.Default){pool.filter{it.id!=skip}.shuffled().take(100)}
                play(q)
            }
        }
        SideEffect {shake={mix()}}
        val liked=remember(saved){saved.optJSONArray("liked").strings().reversed().toSet()}
        val lists=remember(saved,index){
            buildMap<String,List<Track>>{
                put("Понравилось",liked.mapNotNull(index::get))
                val a=saved.optJSONArray("playlists")
                for(i in 0 until (a?.length()?:0)){
                    val row=a!!.getJSONObject(i)
                    var title=row.getString("name")
                    while(containsKey(title))title+=" ·"
                    put(title,row.optJSONArray("tracks").strings().mapNotNull(index::get))
                }
            }
        }
        val visible by produceState(tracks,query,tracks,tab,chosen,if(tab==2)lists else null){
            val subset=chosen?.let{lists[it]}?:tracks
            if(tab!=1||query.isBlank()){value=subset;return@produceState}
            delay(180)
            val words=query.trim().lowercase().replace('ё','е').split(" ")
            value=withContext(Dispatchers.Default){subset.filter{song->words.all{song.key.contains(it)}}}
        }
        var creating by remember{mutableStateOf(false)}
        var adding by remember{mutableStateOf<Track?>(null)}
        val track=index[current]
        fun heart(t:Track){change(JSONObject().put("type","like").put("value",t.id !in liked).put("id",t.id))}
        BackHandler(expanded||chosen!=null||tab!=0){
            when {expanded->expanded=false;chosen!=null->chosen=null;else->tab=0}
        }
        Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)){
            Column(Modifier.fillMaxSize()){
                LazyColumn(Modifier.weight(1f).fillMaxWidth(),contentPadding=PaddingValues(horizontal=18.dp,vertical=12.dp),verticalArrangement=Arrangement.spacedBy(10.dp)){
                    item{
                        Row(verticalAlignment=Alignment.CenterVertically){
                            if(chosen!=null)IconButton({chosen=null}){Icon(Icons.Rounded.ArrowBack,"Назад")}
                            Text(chosen?:listOf("pulse","Поиск","Плейлисты")[tab],Modifier.weight(1f),fontSize=32.sp,fontWeight=FontWeight.Black,maxLines=1,overflow=TextOverflow.Ellipsis)
                            IconButton({refresh++}){Icon(Icons.Rounded.Refresh,"Обновить")}
                            IconButton({login=true}){Icon(Icons.Rounded.AccountCircle,"Аккаунт",tint=if(token.isEmpty())muted else lilac)}
                        }
                    }
                    if(tab==0){
                        item{Box(Modifier.fillMaxWidth().height(150.dp).clip(RoundedCornerShape(24.dp)).background(Brush.linearGradient(listOf(Color(0xFF6039CC),Color(0xFFB33893),Color(0xFFED7652)))).clickable{mix()}.padding(20.dp)){
                            Text("Твоя волна",fontSize=27.sp,fontWeight=FontWeight.Black)
                            Icon(Icons.Rounded.PlayCircle,"Играть",Modifier.align(Alignment.BottomEnd).size(54.dp))
                        }}
                        if(latest.isNotEmpty()){
                            item{Text("Новинки в Pulse",fontWeight=FontWeight.Bold,fontSize=22.sp)}
                            item{LazyRow(horizontalArrangement=Arrangement.spacedBy(12.dp)){
                                itemsIndexed(latest,key={_,song->song.id}){i,song->
                                    Column(Modifier.width(126.dp).clickable{play(latest,i)}){
                                        Cover(song,126)
                                        Spacer(Modifier.height(6.dp))
                                        Text(song.title,maxLines=1,overflow=TextOverflow.Ellipsis,fontWeight=FontWeight.Bold)
                                        Text(song.artist,maxLines=1,overflow=TextOverflow.Ellipsis,fontSize=12.sp,color=muted)
                                    }
                                }
                            }}
                        }
                        item{Text("В медиатеке",fontWeight=FontWeight.Bold,fontSize=22.sp)}
                    }
                    if(tab==1)item{OutlinedTextField(query,{query=it},Modifier.fillMaxWidth(),singleLine=true,shape=RoundedCornerShape(20.dp),placeholder={Text("Трек, артист или альбом")},leadingIcon={Icon(Icons.Rounded.Search,null)})}
                    if(tab==2&&chosen==null){
                        if(token.isEmpty())item{Button({login=true}){Text("Войти в Pulse")}}
                        else item{Button({creating=true}){Text("+  Новый плейлист")}}
                        items(lists.keys.toList()){title->
                            val songs=lists[title].orEmpty()
                            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(panel).clickable{chosen=title}.padding(10.dp),verticalAlignment=Alignment.CenterVertically){
                                Cover(songs.firstOrNull(),72)
                                Column(Modifier.padding(start=16.dp)){Text(title,fontWeight=FontWeight.Bold);Text("Треков: "+songs.size,color=muted)}
                            }
                        }
                    }else{
                        val result=visible
                        if(result.isEmpty())item{Text(if(tracks.isEmpty())"Загрузка каталога…" else "Здесь пока пусто",color=muted)}
                        itemsIndexed(result,key={_,song->song.id}){i,t->
                            Row(Modifier.fillMaxWidth().clickable{play(result,i)},verticalAlignment=Alignment.CenterVertically){
                                Cover(t,54)
                                Labels(t,t.id==current,Modifier.weight(1f))
                                if(token.isNotEmpty())IconButton({adding=t}){Icon(Icons.Rounded.Add,"В плейлист")}
                                IconButton({heart(t)}){Heart(t.id in liked)}
                            }
                        }
                    }
                }
                if(track!=null)Row(Modifier.padding(horizontal=10.dp).fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(panel).clickable{expanded=true}.padding(8.dp),verticalAlignment=Alignment.CenterVertically){
                    Cover(track,48);Labels(track,false,Modifier.weight(1f));Toggle(p,playing)
                    IconButton({p.seekToNextMediaItem()}){Icon(Icons.Rounded.SkipNext,"Дальше")}
                }
                if(!WindowInsets.isImeVisible)NavigationBar(containerColor=ink,windowInsets=WindowInsets(0)){
                    listOf(Icons.Rounded.Home,Icons.Rounded.Search,Icons.Rounded.LibraryMusic).forEachIndexed{i,icon->
                        NavigationBarItem(tab==i,{tab=i;chosen=null},icon={Icon(icon,null)},label={Text(listOf("Главная","Поиск","Плейлисты")[i])})
                    }
                }
            }
            if(expanded&&track!=null)FullPlayer(track,p,playing,track.id in liked,{heart(track)},{expanded=false})
            val glow=remember{androidx.compose.animation.core.Animatable(0f)}
            LaunchedEffect(flash){if(flash>0){glow.snapTo(0.82f);glow.animateTo(0f,androidx.compose.animation.core.tween(540))}}
            Box(Modifier.fillMaxSize().graphicsLayer{alpha=glow.value}.background(Brush.linearGradient(listOf(lilac,Color.Transparent,Color(0xFFEF689F)))))
            SnackbarHost(snack,Modifier.align(Alignment.BottomCenter))
        }
        if(creating){
            var name by remember{mutableStateOf("")}
            AlertDialog(onDismissRequest={creating=false},title={Text("Новый плейлист")},text={
                OutlinedTextField(name,{name=it.take(100)},singleLine=true,label={Text("Название")})
            },confirmButton={Button(enabled=name.isNotBlank(),onClick={
                change(JSONObject().put("type","playlist").put("id",java.util.UUID.randomUUID().toString()).put("name",name.trim()))
                creating=false
            }){Text("Создать")}})
        }
        adding?.let{song->
            val options=saved.optJSONArray("playlists")?:JSONArray()
            AlertDialog(onDismissRequest={adding=null},title={Text("Добавить в плейлист")},text={
                Column(Modifier.verticalScroll(rememberScrollState())){
                    if(options.length()==0)Text("Создай плейлист во вкладке «Плейлисты»")
                    for(i in 0 until options.length()){
                        val row=options.getJSONObject(i)
                        TextButton({
                            change(JSONObject().put("type","add").put("id",song.id).put("playlist",row.getString("id")))
                            adding=null
                        }){Text(row.getString("name"))}
                    }
                }
            },confirmButton={TextButton({adding=null}){Text("Закрыть")}})
        }
        if(login)Account(token,shaking,{shaking=it;prefs.edit().putBoolean("shake",it).apply();listen()},{login=false}){new->
            p.clearMediaItems();expanded=false;chosen=null;login=false;saved=JSONObject();tracks=emptyList();latest=emptyList()
            prefs.edit().putString("token",new).apply();token=new
        }
    }
}

@Composable private fun Cover(t:Track?,size:Int){
    AsyncImage(t?.cover,null,Modifier.size(size.dp).clip(RoundedCornerShape(10.dp)).background(Color(0xFF393449)),contentScale=ContentScale.Crop)
}
@OptIn(ExperimentalFoundationApi::class)
@Composable private fun Labels(t:Track,active:Boolean,modifier:Modifier,scroll:Boolean=false){
    val line=if(scroll) Modifier.basicMarquee(iterations=Int.MAX_VALUE) else Modifier
    Column(modifier.padding(horizontal=12.dp)){
        Text(t.title,modifier=line,fontWeight=FontWeight.Bold,maxLines=1,overflow=TextOverflow.Ellipsis,color=if(active)lilac else Color.White)
        Text(t.artist,modifier=line,fontSize=13.sp,maxLines=1,overflow=TextOverflow.Ellipsis,color=muted)
    }
}
@Composable private fun Heart(liked:Boolean){
    Icon(if(liked)Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,"Понравилось",tint=if(liked)lilac else muted)
}
@Composable private fun Toggle(p:Player,playing:Boolean,size:Int=32){
    IconButton({if(p.playWhenReady)p.pause() else p.play()},Modifier.size(maxOf(48,size).dp)){
        Icon(if(playing)Icons.Rounded.PauseCircle else Icons.Rounded.PlayCircle,"Пауза или воспроизведение",Modifier.size(size.dp))
    }
}
@Composable private fun FullPlayer(t:Track,p:Player,playing:Boolean,liked:Boolean,like:()->Unit,close:()->Unit){
    var shuffle by remember{mutableStateOf(p.shuffleModeEnabled)}
    Column(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color(0xFF37314D),ink))).verticalScroll(rememberScrollState()).padding(22.dp),horizontalAlignment=Alignment.CenterHorizontally){
        IconButton(close,Modifier.align(Alignment.Start)){Icon(Icons.Rounded.KeyboardArrowDown,"Свернуть")}
        Box(Modifier.widthIn(max=460.dp).fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(24.dp)).background(panel)){
            AsyncImage(t.cover,null,Modifier.fillMaxSize(),contentScale=ContentScale.Crop)
            if(t.video.startsWith("$base/api/animated-artwork/"))key(t.video){MotionCover(t.video,playing)}
        }
        Spacer(Modifier.height(32.dp))
        key(t.id){ Labels(t,false,Modifier.fillMaxWidth(),scroll=true) }
        Position(p,t.id,playing)
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceEvenly,verticalAlignment=Alignment.CenterVertically){
            IconButton({shuffle=!shuffle;p.shuffleModeEnabled=shuffle}){Icon(Icons.Rounded.Shuffle,"Перемешать",tint=if(shuffle)lilac else muted)}
            IconButton({if(p.currentPosition>=5000)p.seekTo(0L) else p.seekToPreviousMediaItem()}){Icon(Icons.Rounded.SkipPrevious,"Назад",Modifier.size(36.dp))}
            Toggle(p,playing,70)
            IconButton({p.seekToNextMediaItem()}){Icon(Icons.Rounded.SkipNext,"Дальше",Modifier.size(36.dp))}
            IconButton(like){Heart(liked)}
        }
    }
}
@Composable private fun Position(p:Player,id:String,playing:Boolean){
    var value by remember(id){mutableFloatStateOf(0f)}
    var dragging by remember(id){mutableStateOf(false)}
    val owner=LocalLifecycleOwner.current
    LaunchedEffect(owner,id,playing){
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED){
            do{
                if(!dragging&&p.duration>0)value=(p.currentPosition.toFloat()/p.duration).coerceIn(0f,1f)
                if(playing)delay(400)
            }while(playing&&isActive)
        }
    }
    Slider(value,{dragging=true;value=it},onValueChangeFinished={if(p.duration>0)p.seekTo((value*p.duration).toLong());dragging=false})
}
@Composable private fun Account(token:String,shake:Boolean,toggle:(Boolean)->Unit,close:()->Unit,done:(String)->Unit){
    var email by remember{mutableStateOf("")}
    var password by remember{mutableStateOf("")}
    var id by remember{mutableStateOf("")}
    var code by remember{mutableStateOf("")}
    var error by remember{mutableStateOf("")}
    var register by remember{mutableStateOf(false)}
    var busy by remember{mutableStateOf(false)}
    val scope=rememberCoroutineScope()
    AlertDialog(onDismissRequest=close,title={Text("Pulse")},text={
        Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(10.dp)){
            Row(verticalAlignment=Alignment.CenterVertically){Text("Волна при встряхивании",Modifier.weight(1f));Switch(shake,toggle)}
            if(token.isEmpty()){
                if(id.isEmpty()){
                    OutlinedTextField(email,{email=it},label={Text("Почта")},singleLine=true)
                    OutlinedTextField(password,{password=it},label={Text("Пароль")},visualTransformation=PasswordVisualTransformation(),singleLine=true)
                    TextButton({register=!register},enabled=!busy){Text(if(register)"Уже есть аккаунт" else "Создать аккаунт")}
                }else OutlinedTextField(code,{code=it},label={Text("Код из письма")},singleLine=true)
            }
            if(error.isNotBlank())Text(error,color=Color(0xFFFF9898))
        }
    },confirmButton={
        Button(enabled=!busy,onClick={
            busy=true
            scope.launch{
                try{
                    if(token.isNotEmpty()){
                        runCatching{request("auth/logout",token,JSONObject())};done("")
                    }else if(id.isEmpty()){
                        id=request("auth/code/start",body=JSONObject().put("email",email.trim()).put("password",password).put("purpose",if(register)"register" else "login")).getString("challengeId")
                        password="";error=""
                    }else{
                        done(request("auth/code/verify",body=JSONObject().put("challengeId",id).put("code",code.trim())).getString("token"))
                    }
                }catch(e:Exception){error=e.message?:"Ошибка входа"}finally{busy=false}
            }
        }){Text(when{token.isNotEmpty()->"Выйти";id.isNotEmpty()->"Подтвердить";register->"Регистрация";else->"Войти"})}
    },dismissButton={TextButton(close){Text("Закрыть")}})
}

// A single silent loop lives only while the expanded player is visible.
@Composable private fun MotionCover(url:String,playing:Boolean){
    val context=LocalContext.current
    val owner=LocalLifecycleOwner.current
    var active by remember{mutableStateOf(owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED))}
    DisposableEffect(owner){
        val observer=LifecycleEventObserver{_,_->active=owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)}
        owner.lifecycle.addObserver(observer)
        onDispose{owner.lifecycle.removeObserver(observer)}
    }
    if(!active||context.getSystemService(PowerManager::class.java).isPowerSaveMode)return
    var ready by remember{mutableStateOf(false)}
    val video=remember{ExoPlayer.Builder(context.applicationContext).build()}
    DisposableEffect(video){
        video.volume=0f
        video.repeatMode=Player.REPEAT_MODE_ONE
        video.addListener(object:Player.Listener{
            override fun onRenderedFirstFrame(){ready=true}
            override fun onPlayerError(error:PlaybackException){ready=false}
        })
        video.setMediaItem(MediaItem.fromUri(url))
        video.prepare()
        onDispose{video.release()}
    }
    LaunchedEffect(playing){video.playWhenReady=playing}
    AndroidView(factory={TextureView(it).also{v->video.setVideoTextureView(v)}},
        modifier=Modifier.fillMaxSize().graphicsLayer{alpha=if(ready)1f else 0f;scaleY=4f/3f})
}
