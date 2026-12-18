#import "WPViewController.h"
#import "WPPlayer.h"

// Under the media partition, so MP3s can be added over plain AFC (no SSH needed).
#define MUSIC_DIR @"/var/mobile/Media/WinPod"
// Played at launch and always first in the list. User-supplied; not in the repo.
#define INTRO_FILE @"intro.mp3"

@implementation WPViewController {
    WPPlayer *player;
    NSArray *tracks;  // full paths
    NSInteger current;
    UILabel *titleLabel, *timeLabel, *loadLabel;
    UIButton *playButton;
    UISwitch *eqSwitch;
    UITableView *table;
    NSTimer *timer;
}

- (id)init {
    if ((self = [super init])) {
        player = [[WPPlayer alloc] init];
        current = -1;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(trackFinished:)
                                                     name:WPPlayerTrackFinished object:player];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [timer invalidate];
    [player release];
    [tracks release];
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
        NSString *p = [MUSIC_DIR stringByAppendingPathComponent:n];
        if ([[n lowercaseString] isEqualToString:INTRO_FILE]) [paths insertObject:p atIndex:0];
        else [paths addObject:p];
    }
    [tracks release];
    tracks = [paths copy];
    [table reloadData];
}

- (void)playIndex:(NSInteger)i {
    if (i < 0 || i >= (NSInteger)[tracks count]) {
        [player stop];
        current = -1;
        [self refresh];
        return;
    }
    current = i;
    if (![player playFile:[tracks objectAtIndex:i]])
        titleLabel.text = @"Cannot play this file";
    [table selectRowAtIndexPath:[NSIndexPath indexPathForRow:i inSection:0] animated:YES
                 scrollPosition:UITableViewScrollPositionNone];
    [self refresh];
}

- (void)playIntroIfPresent {
    if ([tracks count] && [[[[tracks objectAtIndex:0] lastPathComponent] lowercaseString] isEqualToString:INTRO_FILE])
        [self playIndex:0];
}

- (void)trackFinished:(NSNotification *)n {
    [self playIndex:current + 1];
}

#pragma mark - View

- (UIButton *)button:(NSString *)title x:(CGFloat)x action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    b.frame = CGRectMake(x, 74, 72, 34);
    [b setTitle:title forState:UIControlStateNormal];
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:b];
    return b;
}

- (UILabel *)label:(CGRect)r size:(CGFloat)size {
    UILabel *l = [[[UILabel alloc] initWithFrame:r] autorelease];
    l.font = [UIFont systemFontOfSize:size];
    l.backgroundColor = [UIColor clearColor];
    [self.view addSubview:l];
    return l;
}

- (void)loadView {
    // 320 x 460: the iPod touch 2G screen below the status bar.
    self.view = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 460)] autorelease];
    self.view.backgroundColor = [UIColor whiteColor];

    titleLabel = [self label:CGRectMake(8, 4, 304, 22) size:16];
    timeLabel = [self label:CGRectMake(8, 26, 304, 20) size:14];
    loadLabel = [self label:CGRectMake(8, 46, 304, 20) size:12];
    loadLabel.textColor = [UIColor darkGrayColor];

    [self button:@"|<" x:4 action:@selector(prev)];
    playButton = [self button:@"Play" x:82 action:@selector(playPause)];
    [self button:@"Stop" x:160 action:@selector(stopPressed)];
    [self button:@">|" x:238 action:@selector(next)];

    UILabel *eqLabel = [self label:CGRectMake(8, 116, 60, 27) size:14];
    eqLabel.text = @"EQ";
    eqSwitch = [[[UISwitch alloc] initWithFrame:CGRectMake(40, 116, 94, 27)] autorelease];
    eqSwitch.on = YES;
    [eqSwitch addTarget:self action:@selector(eqToggled) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:eqSwitch];
    UIButton *reset = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    reset.frame = CGRectMake(238, 116, 72, 27);
    [reset setTitle:@"Flat" forState:UIControlStateNormal];
    [reset addTarget:self action:@selector(flat) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:reset];

    // Slider 0 is the preamp, 1..10 the bands. Vertical sliders: rotate a UISlider.
    static NSString *names[11] = { @"Pre", @"60", @"170", @"310", @"600", @"1K", @"3K", @"6K", @"12K", @"14K", @"16K" };
    for (int i = 0; i < 11; i++) {
        CGFloat cx = 15 + i * 29;
        UISlider *s = [[[UISlider alloc] initWithFrame:CGRectMake(0, 0, 110, 23)] autorelease];
        s.transform = CGAffineTransformMakeRotation(-M_PI_2);
        s.center = CGPointMake(cx, 210);
        s.minimumValue = -EQ_MAX_DB;
        s.maximumValue = EQ_MAX_DB;
        s.value = 0;
        s.tag = 100 + i;
        [s addTarget:self action:@selector(sliderMoved:) forControlEvents:UIControlEventValueChanged];
        [self.view addSubview:s];
        UILabel *l = [self label:CGRectMake(cx - 15, 266, 30, 14) size:10];
        l.textAlignment = NSTextAlignmentCenter;
        l.text = names[i];
    }

    table = [[[UITableView alloc] initWithFrame:CGRectMake(0, 284, 320, 176) style:UITableViewStylePlain] autorelease];
    table.dataSource = self;
    table.delegate = self;
    table.rowHeight = 34;
    [self.view addSubview:table];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self loadTracks];
    timer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(tick)
                                           userInfo:nil repeats:YES];
    [self refresh];
}

#pragma mark - Actions

- (void)prev { [self playIndex:current > 0 ? current - 1 : 0]; }
- (void)next { [self playIndex:current + 1]; }
- (void)stopPressed { [player stop]; [self refresh]; }

- (void)playPause {
    if (![player isPlaying]) [self playIndex:current >= 0 ? current : 0];
    else if ([player isPaused]) [player resume];
    else [player pause];
    [self refresh];
}

- (void)eqToggled { player->eq.enabled = eqSwitch.on; }

- (void)sliderMoved:(UISlider *)s {
    int i = (int)s.tag - 100;
    if (i == 0) eq_set_preamp(&player->eq, s.value);
    else eq_set_band(&player->eq, i - 1, s.value);
}

- (void)flat {
    for (int i = 0; i < 11; i++) {
        UISlider *s = (UISlider *)[self.view viewWithTag:100 + i];
        s.value = 0;
        [self sliderMoved:s];
    }
}

#pragma mark - Display

static NSString *mmss(double t) {
    int s = (int)t;
    return [NSString stringWithFormat:@"%d:%02d", s / 60, s % 60];
}

- (void)refresh {
    if (current >= 0 && current < (NSInteger)[tracks count])
        titleLabel.text = [[[tracks objectAtIndex:current] lastPathComponent] stringByDeletingPathExtension];
    else
        titleLabel.text = [tracks count] ? @"WinPod" : @"No music in /var/mobile/Media/WinPod";
    timeLabel.text = [player isPlaying]
        ? [NSString stringWithFormat:@"%@ / %@%@", mmss([player currentTime]), mmss([player duration]),
           [player isPaused] ? @"  (paused)" : @""]
        : @"Stopped";
    [playButton setTitle:([player isPlaying] && ![player isPaused]) ? @"Pause" : @"Play"
                forState:UIControlStateNormal];
}

- (void)tick {
    double dec, eqLoad;
    [player takeLoadDecode:&dec eq:&eqLoad];
    // Share of one second of audio spent on the CPU. Above ~70 % the queue will starve.
    loadLabel.text = [NSString stringWithFormat:@"CPU per audio second: decode %.0f%%  EQ %.0f%%",
                      dec * 100, eqLoad * 100];
    NSLog(@"WinPod load decode=%.3f eq=%.3f", dec, eqLoad);
    [self refresh];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    return [tracks count];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"t"];
    if (!c) c = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"t"] autorelease];
    c.textLabel.font = [UIFont systemFontOfSize:14];
    c.textLabel.text = [NSString stringWithFormat:@"%d. %@", (int)ip.row + 1,
                        [[[tracks objectAtIndex:ip.row] lastPathComponent] stringByDeletingPathExtension]];
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [self playIndex:ip.row];
}

@end
