// Audio Mixing (Navitel / Maps mixed with background music) & CarPlay Greeting Sound / Vietnamese TTS
#import "common.h"
#import <AVFoundation/AVFoundation.h>
#import <substrate.h>

#pragma mark - Background Audio Mixing (AVAudioSession hooks in navigation apps)

static BOOL (*orig_setCategoryError)(id, SEL, AVAudioSessionCategory, NSError **);
static BOOL (*orig_setCategoryOptionsError)(id, SEL, AVAudioSessionCategory, AVAudioSessionCategoryOptions, NSError **);
static BOOL (*orig_setCategoryModeOptionsError)(id, SEL, AVAudioSessionCategory, AVAudioSessionMode, AVAudioSessionCategoryOptions, NSError **);

static AVAudioSessionCategoryOptions cpvn_mixedOptions(AVAudioSessionCategory category, AVAudioSessionCategoryOptions options)
{
    if ([category isEqualToString:AVAudioSessionCategoryPlayback] ||
        [category isEqualToString:AVAudioSessionCategoryPlayAndRecord] ||
        [category isEqualToString:AVAudioSessionCategoryAmbient])
    {
        return options | AVAudioSessionCategoryOptionMixWithOthers | AVAudioSessionCategoryOptionDuckOthers;
    }
    return options;
}

static BOOL hook_setCategoryError(id self, SEL _cmd, AVAudioSessionCategory category, NSError **outError)
{
    if (orig_setCategoryOptionsError)
    {
        AVAudioSessionCategoryOptions opts = cpvn_mixedOptions(category, 0);
        return orig_setCategoryOptionsError(self, @selector(setCategory:withOptions:error:), category, opts, outError);
    }
    return orig_setCategoryError(self, _cmd, category, outError);
}

static BOOL hook_setCategoryOptionsError(id self, SEL _cmd, AVAudioSessionCategory category, AVAudioSessionCategoryOptions options, NSError **outError)
{
    AVAudioSessionCategoryOptions opts = cpvn_mixedOptions(category, options);
    return orig_setCategoryOptionsError(self, _cmd, category, opts, outError);
}

static BOOL hook_setCategoryModeOptionsError(id self, SEL _cmd, AVAudioSessionCategory category, AVAudioSessionMode mode, AVAudioSessionCategoryOptions options, NSError **outError)
{
    AVAudioSessionCategoryOptions opts = cpvn_mixedOptions(category, options);
    return orig_setCategoryModeOptionsError(self, _cmd, category, mode, opts, outError);
}

void CPVNInstallAudioMixHooks(void)
{
    CPVNPrefsReload();
    if (!CPVNAudioMixEnabled())
    {
        return;
    }

    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    if (!bundleID)
    {
        return;
    }

    BOOL shouldMix = NO;
    NSArray<NSString *> *mixApps = CPVNAudioMixApps();
    for (NSString *candidate in mixApps)
    {
        if ([bundleID caseInsensitiveCompare:candidate] == NSOrderedSame)
        {
            shouldMix = YES;
            break;
        }
    }
    // Also match common Navitel/Vietmap bundle prefixes automatically
    NSString *lower = [bundleID lowercaseString];
    if (!shouldMix && ([lower containsString:@"navitel"] || [lower containsString:@"vietmap"]))
    {
        shouldMix = YES;
    }

    if (!shouldMix)
    {
        return;
    }

    Class cls = [AVAudioSession class];
    if (!cls) return;

    MSHookMessageEx(cls, @selector(setCategory:error:), (IMP)hook_setCategoryError, (IMP *)&orig_setCategoryError);
    MSHookMessageEx(cls, @selector(setCategory:withOptions:error:), (IMP)hook_setCategoryOptionsError, (IMP *)&orig_setCategoryOptionsError);
    MSHookMessageEx(cls, @selector(setCategory:mode:options:error:), (IMP)hook_setCategoryModeOptionsError, (IMP *)&orig_setCategoryModeOptionsError);
    CPVNLog(@"Audio mixing hooks installed for %@", bundleID);
}

#pragma mark - CarPlay Connection Greeting (Custom Audio File or Vietnamese TTS)

static AVAudioPlayer *gGreetingPlayer = nil;
static AVSpeechSynthesizer *gGreetingSynth = nil;

static NSString *findCustomGreetingFile(void)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *names = @[@"greeting.mp3", @"greeting.m4a", @"greeting.wav", @"greeting.aac", @"chao.mp3", @"chao.m4a"];
    for (NSString *name in names)
    {
        NSString *fullPath = [CPVN_ASSETS_DIR stringByAppendingPathComponent:name];
        if ([fm fileExistsAtPath:fullPath])
        {
            return fullPath;
        }
    }
    return nil;
}

void CPVNPlayCarPlayGreeting(void)
{
    CPVNPrefsReload();
    if (!CPVNGreetingEnabled())
    {
        return;
    }

    dispatch_async(dispatch_get_main_queue(), CPVN_HEAP(^{
        @try
        {
            AVAudioSession *session = [AVAudioSession sharedInstance];
            [session setCategory:AVAudioSessionCategoryPlayback
                     withOptions:(AVAudioSessionCategoryOptionMixWithOthers | AVAudioSessionCategoryOptionDuckOthers)
                           error:nil];
            [session setActive:YES error:nil];

            NSString *audioPath = findCustomGreetingFile();
            if (audioPath)
            {
                NSURL *url = [NSURL fileURLWithPath:audioPath];
                NSError *err = nil;
                gGreetingPlayer = [[AVAudioPlayer alloc] initWithContentsOfURL:url error:&err];
                if (gGreetingPlayer && !err)
                {
                    [gGreetingPlayer prepareToPlay];
                    [gGreetingPlayer play];
                    CPVNLog(@"Playing custom greeting audio: %@", audioPath);
                    return;
                }
                CPVNLog(@"Failed to play custom greeting %@: %@", audioPath, err);
            }

            // Fallback: speak custom Vietnamese greeting text via AVSpeechSynthesizer
            NSString *text = CPVNGreetingText();
            if (text.length == 0)
            {
                return;
            }
            if (!gGreetingSynth)
            {
                gGreetingSynth = [[AVSpeechSynthesizer alloc] init];
            }
            if ([gGreetingSynth isSpeaking])
            {
                [gGreetingSynth stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
            }
            AVSpeechUtterance *utterance = [AVSpeechUtterance speechUtteranceWithString:text];
            utterance.voice = [AVSpeechSynthesisVoice voiceWithLanguage:@"vi-VN"] ?: [AVSpeechSynthesisVoice voiceWithLanguage:@"en-US"];
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate;
            utterance.volume = 0.95f;
            [gGreetingSynth speakUtterance:utterance];
            CPVNLog(@"Speaking greeting TTS: %@", text);
        }
        @catch (NSException *e)
        {
            CPVNLog(@"CPVNPlayCarPlayGreeting failed: %@", e);
        }
    }));
}
