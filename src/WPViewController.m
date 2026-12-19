#import "WPViewController.h"
#import "WPPlayer.h"
#include <stdlib.h>
#include "eq_presets.h"

// Under the media partition, so MP3s can be added over plain AFC (no SSH needed).
#define MUSIC_DIR @"/var/mobile/Media/WinPod"
// Played once at launch, never in the playlist. The build copies private/demo.mp3 into
// the app as intro.mp3; a file of that name in the music folder also works. Not in the repo.
#define INTRO_FILE @"intro.mp3"
// Winamp EQ presets (.eqf, .q1) the user copies here; they join the built-in ones.
#define EQ_DIR @"/var/mobile/Media/WinPod/EQ"
#define MAX_PRESETS 64
// A classic skin, unpacked: the .bmp files of a .wsz in one folder. User-supplied.
#define SKIN_DIR @"/var/mobile/Media/WinPod/Skin"
// The visualizer runs at 1/TICK frames a second; time and marquee every SLOW ticks
// (0.25 s, the marquee moving 5 px, one character, each time).
#define TICK 0.05
#define SLOW 5
// Home button clicks, posted by the kiosk tweak in SpringBoard (kiosk/WinPodKiosk.m).
#define NOTE_PLAYPAUSE CFSTR("com.jocodes.winpod.home.playpause")
#define NOTE_NEXT CFSTR("com.jocodes.winpod.home.next")

@interface WPViewController (Home)
- (void)homePlayPause;
- (void)homeNext;
@end

// Darwin notifications arrive on the run loop that registered, here the main one.
static void homeNote(CFNotificationCenterRef c, void *observer, CFStringRef name,
                     const void *obj, CFDictionaryRef info) {
    WPViewController *vc = (WPViewController *)observer;
    if (CFStringCompare(name, NOTE_NEXT, 0) == kCFCompareEqualTo) [vc homeNext];
    else [vc homePlayPause];
}

@implementation WPViewController {
    WPPlayer *player;
    NSArray *tracks;  // full paths
    NSInteger current;
    skin_t skin;
    BOOL haveSkin;
    WPSkinView *mainView, *eqView;
    UITableView *table;
    UILabel *note;
    NSTimer *timer;
    int ticks;
    BOOL seeking;
    BOOL introPlaying;
    vis_state vis;
    uint8_t lastTarget[VIS_BARS];
    int newSpectra;   // debug: ticks that got a different spectrum, per second
    char titleBuf[256];
    eq_preset presets[MAX_PRESETS];
    int presetCount;
}

- (id)init {
    if ((self = [super init])) {
        player = [[WPPlayer alloc] init];
        current = -1;
        haveSkin = skin_load_dir(&skin, [SKIN_DIR fileSystemRepresentation]) > 0;
        // Debug: create the folder Media/WinPod/debug to get PNG snapshots of the skin.
        NSString *dbg = [MUSIC_DIR stringByAppendingPathComponent:@"debug"];
        BOOL isDir = NO;
        if ([[NSFileManager defaultManager] fileExistsAtPath:dbg isDirectory:&isDir] && isDir)
            [WPSkinView setSnapshotDir:dbg];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(trackFinished:)
                                                     name:WPPlayerTrackFinished object:player];
        CFNotificationCenterRef dc = CFNotificationCenterGetDarwinNotifyCenter();
        CFNotificationCenterAddObserver(dc, self, homeNote, NOTE_PLAYPAUSE, NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, self, homeNote, NOTE_NEXT, NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    }
    return self;
}

- (void)homePlayPause {
    if ([player isPlaying]) {
        if ([player isPaused]) [player resume]; else [player pause];
    } else {
        [self playIndex:current >= 0 ? current : 0];
    }
    [self refresh];
}

- (void)homeNext {
    [self playIndex:[self step:1]];
}

- (void)dealloc {
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(), self);
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [timer invalidate];
    [player release];
    [tracks release];
    skin_free(&skin);
    [super dealloc];
}

#pragma mark - Tracks

- (void)loadTracks {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:MUSIC_DIR withIntermediateDirectories:YES attributes:nil error:NULL];
    NSArray *names = [[fm contentsOfDirectoryAtPath:MUSIC_DIR error:NULL]
                      sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    NSMutableArray *paths = [NSMutableArray array];
    for (NSString *n in names) {
        NSString *ext = [[n pathExtension] lowercaseString];
        if (![ext isEqualToString:@"mp3"] && ![ext isEqualToString:@"m4a"] && ![ext isEqualToString:@"wav"])
            continue;
        if ([[n lowercaseString] isEqualToString:INTRO_FILE]) continue;
        [paths addObject:[MUSIC_DIR stringByAppendingPathComponent:n]];
    }
    [tracks release];
    tracks = [paths copy];
    [table reloadData];
}

- (NSString *)trackName:(NSInteger)i {
    return [[[tracks objectAtIndex:i] lastPathComponent] stringByDeletingPathExtension];
}

- (void)playIndex:(NSInteger)i {
    if (i < 0 || i >= (NSInteger)[tracks count]) {
        [player stop];
        current = -1;
        [self refresh];
        return;
    }
    current = i;
    introPlaying = NO;
    if (![player playFile:[tracks objectAtIndex:i]]) NSLog(@"WinPod cannot play track %d", (int)i);
    [table selectRowAtIndexPath:[NSIndexPath indexPathForRow:i inSection:0] animated:YES
                 scrollPosition:UITableViewScrollPositionMiddle];
    mainView->main.marquee_px = 0;
    [self refresh];
}

- (void)playIntroIfPresent {
    NSString *p = [[NSBundle mainBundle] pathForResource:@"intro" ofType:@"mp3"];
    if (!p) p = [MUSIC_DIR stringByAppendingPathComponent:INTRO_FILE];
    if (![[NSFileManager defaultManager] fileExistsAtPath:p]) return;
    introPlaying = [player playFile:p];
    mainView->main.marquee_px = 0;
    [self refresh];
}

// Next (dir 1) or previous (dir -1) track under the shuffle and repeat switches.
- (NSInteger)step:(NSInteger)dir {
    NSInteger n = [tracks count];
    if (n == 0) return -1;
    if (mainView->main.shuffle && n > 1) {
        NSInteger r = arc4random() % (n - 1);
        return (current >= 0 && r >= current) ? r + 1 : r;   // any track but the current one
    }
    NSInteger i = current + dir;
    if (mainView->main.repeat) i = (i + n) % n;
    return i < 0 ? 0 : i;
}

- (void)trackFinished:(NSNotification *)n {
    if (introPlaying) {   // the intro stands alone: stop, and wait for Play
        introPlaying = NO;
        [self refresh];
        return;
    }
    [self playIndex:[self step:1]];
}

#pragma mark - EQ presets

// The EQ (on/off, preamp, 10 bands) is kept in NSUserDefaults between launches.
static NSString *const kEQOn = @"eqOn", *const kEQPreamp = @"eqPreamp", *const kEQBands = @"eqBands";

- (void)saveEQ {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSMutableArray *bands = [NSMutableArray arrayWithCapacity:10];
    for (int b = 0; b < 10; b++) [bands addObject:[NSNumber numberWithFloat:eqView->eq.band_db[b]]];
    [d setBool:eqView->eq.on forKey:kEQOn];
    [d setFloat:eqView->eq.preamp_db forKey:kEQPreamp];
    [d setObject:bands forKey:kEQBands];
    [d synchronize];   // the app can be killed from the switcher without a callback
}

- (void)restoreEQ {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSArray *bands = [d arrayForKey:kEQBands];
    if ([bands count] != 10) return;   // first launch: keep the defaults
    eqView->eq.on = [d boolForKey:kEQOn];
    player->eq.enabled = eqView->eq.on;
    eqView->eq.preamp_db = [d floatForKey:kEQPreamp];
    eq_set_preamp(&player->eq, eqView->eq.preamp_db);
    for (int b = 0; b < 10; b++) {
        eqView->eq.band_db[b] = [[bands objectAtIndex:b] floatValue];
        eq_set_band(&player->eq, b, eqView->eq.band_db[b]);
    }
}

- (void)loadPresets {
    presetCount = 0;
    for (int i = 0; i < eq_builtin_count && presetCount < MAX_PRESETS; i++)
        presets[presetCount++] = eq_builtin_presets[i];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *names = [[fm contentsOfDirectoryAtPath:EQ_DIR error:NULL]
                      sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    for (NSString *n in names) {
        NSString *ext = [[n pathExtension] lowercaseString];
        if (![ext isEqualToString:@"eqf"] && ![ext isEqualToString:@"q1"]) continue;
        NSData *d = [NSData dataWithContentsOfFile:[EQ_DIR stringByAppendingPathComponent:n]];
        int got = eq_presets_parse([d bytes], [d length], presets + presetCount, MAX_PRESETS - presetCount);
        if (got < 0) { NSLog(@"WinPod: not a Winamp EQ file: %@", n); continue; }
        // An .eqf often stores an empty or generic name: use the file name for a single preset.
        if (got == 1 && [ext isEqualToString:@"eqf"])
            strlcpy(presets[presetCount].name, [[n stringByDeletingPathExtension] UTF8String],
                    sizeof presets[presetCount].name);
        presetCount += got;
    }
}

- (void)showPresets {
    [self loadPresets];   // read the EQ folder again, so new files show without a restart
    UIActionSheet *sheet = [[[UIActionSheet alloc] initWithTitle:@"EQ presets" delegate:self
                                               cancelButtonTitle:nil destructiveButtonTitle:nil
                                               otherButtonTitles:nil] autorelease];
    for (int i = 0; i < presetCount; i++)
        [sheet addButtonWithTitle:[NSString stringWithUTF8String:presets[i].name] ?: @"?"];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:@"Cancel"];
    [sheet showInView:self.view];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)i {
    if (i < 0 || i >= presetCount) return;
    const eq_preset *p = &presets[i];
    eqView->eq.preamp_db = p->preamp_db;
    eq_set_preamp(&player->eq, p->preamp_db);
    for (int b = 0; b < 10; b++) {
        eqView->eq.band_db[b] = p->band_db[b];
        eq_set_band(&player->eq, b, p->band_db[b]);
    }
    [self saveEQ];
    [self refresh];
}

#pragma mark - View

- (void)loadView {
    self.view = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 480)] autorelease];
    self.view.backgroundColor = [UIColor blackColor];

    // 320 / 275: the skin fills the screen width. Not a whole number, so some pixel
    // columns are doubled; nearest-neighbour keeps them sharp.
    CGFloat k = 320.0f / SKIN_W;
    mainView = [[[WPSkinView alloc] initWithSkin:&skin eq:NO scale:k] autorelease];
    eqView = [[[WPSkinView alloc] initWithSkin:&skin eq:YES scale:k] autorelease];
    mainView.delegate = self;
    eqView.delegate = self;
    mainView.center = CGPointMake(160, SKIN_H * k / 2);
    eqView.center = CGPointMake(160, SKIN_H * k * 1.5f);
    mainView->main.volume = 1;
    mainView->main.eq_on = 1;
    mainView->main.pl_on = 1;
    eqView->eq.on = player->eq.enabled;
    [self restoreEQ];

    table = [[[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain] autorelease];
    table.dataSource = self;
    table.delegate = self;
    table.rowHeight = 26;
    table.backgroundColor = [UIColor blackColor];
    table.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self.view addSubview:table];

    if (haveSkin) {
        [self.view addSubview:mainView];
        [self.view addSubview:eqView];
    } else {
        note = [[[UILabel alloc] initWithFrame:CGRectMake(10, 10, 300, 100)] autorelease];
        note.numberOfLines = 0;
        note.font = [UIFont systemFontOfSize:14];
        note.textColor = [UIColor greenColor];
        note.backgroundColor = [UIColor blackColor];
        note.text = @"No skin found. Unzip a classic Winamp .wsz skin and copy its files to "
                    @"Media/WinPod/Skin, then start WinPod again.";
        [self.view addSubview:note];
    }
    [self layout];
}

- (void)layout {
    CGFloat h = floorf(SKIN_H * 320.0f / SKIN_W);
    CGFloat y = haveSkin ? h : 120;
    eqView.hidden = !mainView->main.eq_on;
    if (haveSkin && mainView->main.eq_on) y += h;
    table.frame = CGRectMake(0, y, 320, 480 - y);
    table.hidden = haveSkin && !mainView->main.pl_on;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self loadTracks];
    timer = [NSTimer scheduledTimerWithTimeInterval:TICK target:self selector:@selector(tick)
                                           userInfo:nil repeats:YES];
    [self refresh];
}

#pragma mark - Skin actions

- (void)skinView:(WPSkinView *)v tapped:(int)el {
    skin_main_state *m = &mainView->main;
    switch (el) {
    case SK_PREV: [self playIndex:[self step:-1]]; break;
    case SK_NEXT: [self playIndex:[self step:1]]; break;
    case SK_PLAY:
        if ([player isPaused]) [player resume];
        else [self playIndex:current >= 0 ? current : 0];   // Winamp restarts a playing track
        break;
    case SK_PAUSE:
        if ([player isPaused]) [player resume]; else [player pause];
        break;
    case SK_STOP: [player stop]; break;
    case SK_EJECT: [self loadTracks]; break;   // no file dialog: re-read the music folder
    case SK_SHUFFLE: m->shuffle = !m->shuffle; break;
    case SK_REPEAT: m->repeat = !m->repeat; break;
    case SK_EQBTN: m->eq_on = !m->eq_on; [self layout]; break;
    case SK_PLBTN: m->pl_on = !m->pl_on; [self layout]; break;
    case SK_EQ_ON:
        eqView->eq.on = !eqView->eq.on;
        player->eq.enabled = eqView->eq.on;
        [self saveEQ];
        break;
    case SK_EQ_AUTO: eqView->eq.autoload = !eqView->eq.autoload; break;
    case SK_EQ_PRESETS: [self showPresets]; break;
    }
    [self refresh];
}

- (void)skinView:(WPSkinView *)v slider:(int)el value:(float)value done:(BOOL)done {
    skin_main_state *m = &mainView->main;
    if (el == SK_POS) {
        // The thumb follows the finger; the seek happens once, on release.
        seeking = !done;
        m->position = value;
        if (done) [player seekTo:value * [player duration]];
    } else if (el == SK_VOL) {
        m->volume = value;
        [player setVolume:value];
    } else if (el == SK_BAL) {
        if (fabsf(value) < 0.08f) value = 0;   // snap to centre
        m->balance = value;
        [player setBalance:value];
    } else if (el == SK_EQ_PREAMP) {
        eqView->eq.preamp_db = value;
        eq_set_preamp(&player->eq, value);
    } else if (el >= SK_EQ_BAND0 && el < SK_EQ_BAND0 + 10) {
        eqView->eq.band_db[el - SK_EQ_BAND0] = value;
        eq_set_band(&player->eq, el - SK_EQ_BAND0, value);
    }
    if (done && (el == SK_EQ_PREAMP || (el >= SK_EQ_BAND0 && el < SK_EQ_BAND0 + 10)))
        [self saveEQ];
    [self refresh];
}

#pragma mark - Display

- (void)refresh {
    skin_main_state *m = &mainView->main;
    BOOL on = [player isPlaying];
    m->play_state = !on ? SK_STOPPED : [player isPaused] ? SK_PAUSED : SK_PLAYING;
    m->seconds = (int)[player currentTime];
    double len = [player duration];
    if (on && !seeking) m->position = len > 0 ? [player currentTime] / len : 0;
    m->kbps = [player kbps];
    m->khz = [player khz];
    m->channels = [player channels];

    NSString *t;
    if (introPlaying) {
        t = @"Winamp intro";
    } else if (current >= 0 && current < (NSInteger)[tracks count]) {
        int s = (int)len;
        t = [NSString stringWithFormat:@"%d. %@ (%d:%02d)", (int)current + 1, [self trackName:current], s / 60, s % 60];
    } else {
        t = [tracks count] ? @"WinPod" : @"No music in Media/WinPod";
    }
    if ([t length] * 5 > 154) t = [t stringByAppendingString:@"  ***  "];   // gap between laps
    // Latin-1, so the skin font can show Å Ö Ä; characters outside Latin-1 become '?'.
    NSData *d = [t dataUsingEncoding:NSISOLatin1StringEncoding allowLossyConversion:YES];
    size_t n = MIN([d length], sizeof titleBuf - 1);
    memcpy(titleBuf, [d bytes], n);
    titleBuf[n] = 0;
    m->title = titleBuf;

    [mainView update];
    if (!eqView.hidden) [eqView update];
}

- (void)tick {
    skin_main_state *m = &mainView->main;
    ticks++;
    // Spectrum: while playing, follow the audio; otherwise let the bars fall to zero.
    uint8_t target[VIS_BARS];
    if (!([player isPlaying] && ![player isPaused] && [player spectrum:target]))
        memset(target, 0, sizeof target);
    if (memcmp(target, lastTarget, sizeof target) != 0) newSpectra++;
    memcpy(lastTarget, target, sizeof target);
    if (!([player isPaused])) vis_step(&vis, target, m->vis, m->vis_peak);

    if (ticks % SLOW == 0) {
        if (strlen(titleBuf) * 5 > 154) m->marquee_px += 5;
        [self refresh];   // time, position, title; also redraws
    } else {
        [mainView update];   // spectrum only; skipped when nothing changed
    }
    if (ticks % (int)(1 / TICK + 0.5) == 0) {
        double dec, eqLoad, visLoad = [player takeVisLoad];
        [player takeLoadDecode:&dec eq:&eqLoad];
        NSLog(@"WinPod load decode=%.3f eq=%.3f vis=%.3f draw=%.3f clk=%u new=%d", dec, eqLoad, visLoad,
              [WPSkinView takeDrawLoad], [player takeClockChanges], newSpectra);
        newSpectra = 0;
    }
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    return [tracks count];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"t"];
    if (!c) {
        c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"t"] autorelease];
        c.textLabel.font = [UIFont fontWithName:@"Arial" size:13];
        c.textLabel.textColor = [UIColor greenColor];
        c.textLabel.highlightedTextColor = [UIColor whiteColor];
        c.textLabel.backgroundColor = [UIColor clearColor];
        UIView *sel = [[[UIView alloc] init] autorelease];
        sel.backgroundColor = [UIColor colorWithRed:0 green:0 blue:0.78f alpha:1];
        c.selectedBackgroundView = sel;
    }
    c.textLabel.text = [NSString stringWithFormat:@"%d. %@", (int)ip.row + 1, [self trackName:ip.row]];
    return c;
}

- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)c forRowAtIndexPath:(NSIndexPath *)ip {
    c.backgroundColor = [UIColor blackColor];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [self playIndex:ip.row];
}

@end
