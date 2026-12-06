#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <Security/Security.h>

static NSString * const OJTargetBundleIdentifier = @"com.exodusmovement.exodus";
static NSString * const OJKeychainService = @"com.venice.exodusoverlay.testnet.wallet";
static NSString * const OJKeychainAccount = @"sepolia-disposable-wallet-v1";
static NSString * const OJSepoliaRPC = @"https://ethereum-sepolia-rpc.publicnode.com";
static NSString * const OJGestureName = @"com.venice.exodusoverlay.testnet.gesture";

static NSDictionary *OJReply(BOOL ok, NSDictionary *payload, NSString *error) {
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithDictionary:payload ?: @{}];
    result[@"ok"] = @(ok);
    if (error.length > 0) {
        result[@"error"] = error;
    }
    return result;
}

typedef void (^OJWebReplyHandler)(id _Nullable reply, NSString * _Nullable errorMessage);

static void OJSendReply(OJWebReplyHandler replyHandler, id reply) {
    dispatch_async(dispatch_get_main_queue(), ^{ replyHandler(reply, nil); });
}

@interface OJWeakMessageHandler : NSObject <WKScriptMessageHandlerWithReply>
@property (nonatomic, weak) id<WKScriptMessageHandlerWithReply> target;
@end

@implementation OJWeakMessageHandler
- (void)userContentController:(WKUserContentController *)userContentController
       didReceiveScriptMessage:(WKScriptMessage *)message
                 replyHandler:(void (^)(id _Nullable reply, NSString * _Nullable errorMessage))replyHandler {
    id<WKScriptMessageHandlerWithReply> target = self.target;
    if (target) {
        [target userContentController:userContentController
               didReceiveScriptMessage:message
                         replyHandler:replyHandler];
    } else {
        OJSendReply(replyHandler, OJReply(NO, nil, @"The wallet bridge is unavailable."));
    }
}
@end

@interface OJRedirectGuard : NSObject <NSURLSessionTaskDelegate>
@end

@implementation OJRedirectGuard
- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest * _Nullable))completionHandler {
    completionHandler(nil);
}
@end

@interface OJOverlayController : UIViewController <WKNavigationDelegate, WKScriptMessageHandlerWithReply>
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) NSURL *bundleURL;
@property (nonatomic, strong) NSURL *htmlURL;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) OJRedirectGuard *redirectGuard;
@property (nonatomic, strong) dispatch_queue_t walletQueue;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDate *> *authorizationTickets;
@property (nonatomic, strong) OJWeakMessageHandler *weakMessageHandler;
@property (nonatomic) BOOL pageLoaded;
@property (nonatomic) BOOL shouldUnlockWhenReady;
- (BOOL)isTrustedMessage:(WKScriptMessage *)message;
- (void)readWalletWithReply:(OJWebReplyHandler)replyHandler;
- (void)createWalletFromMessage:(NSDictionary *)body reply:(OJWebReplyHandler)replyHandler;
- (void)authorizeTransactionWithReply:(OJWebReplyHandler)replyHandler;
- (void)cancelAuthorization:(id)ticketValue;
- (BOOL)consumeAuthorizationTicket:(id)ticketValue;
- (void)performReadRPCFromMessage:(NSDictionary *)body reply:(OJWebReplyHandler)replyHandler;
- (void)broadcastTransactionFromMessage:(NSDictionary *)body reply:(OJWebReplyHandler)replyHandler;
- (void)performRPCMethod:(NSString *)method params:(NSArray *)params completion:(void (^)(id result, NSString *error))completion;
- (void)unlockWallet;
- (void)lockWallet;
- (void)closeOverlay;
@end

@implementation OJOverlayController

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _walletQueue = dispatch_queue_create("com.venice.exodusoverlay.wallet", DISPATCH_QUEUE_SERIAL);
        _authorizationTickets = [NSMutableDictionary dictionary];

        NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        configuration.URLCache = nil;
        configuration.HTTPCookieStorage = nil;
        configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        configuration.timeoutIntervalForRequest = 20.0;
        configuration.HTTPShouldSetCookies = NO;
        _redirectGuard = [[OJRedirectGuard alloc] init];
        _session = [NSURLSession sessionWithConfiguration:configuration delegate:_redirectGuard delegateQueue:nil];

        NSString *bundlePath = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks/ExodusOverlay.bundle"];
        NSBundle *resourceBundle = [NSBundle bundleWithPath:bundlePath];
        if (!resourceBundle) {
            resourceBundle = [NSBundle bundleWithPath:[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"ExodusOverlay.bundle"]];
        }
        _bundleURL = resourceBundle.bundleURL;
        _htmlURL = [resourceBundle URLForResource:@"overlay" withExtension:@"html"];
    }
    return self;
}

- (void)loadView {
    UIView *rootView = [[UIView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    rootView.backgroundColor = UIColor.clearColor;
    rootView.opaque = NO;
    self.view = rootView;

    WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
    configuration.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    configuration.preferences.javaScriptCanOpenWindowsAutomatically = NO;

    WKUserContentController *contentController = [[WKUserContentController alloc] init];
    OJWeakMessageHandler *weakHandler = [[OJWeakMessageHandler alloc] init];
    weakHandler.target = self;
    self.weakMessageHandler = weakHandler;
    [contentController addScriptMessageHandlerWithReply:weakHandler
                                           contentWorld:WKContentWorld.pageWorld
                                                   name:@"wallet"];
    configuration.userContentController = contentController;

    WKWebView *webView = [[WKWebView alloc] initWithFrame:self.view.bounds configuration:configuration];
    webView.translatesAutoresizingMaskIntoConstraints = NO;
    webView.backgroundColor = UIColor.clearColor;
    webView.opaque = NO;
    webView.scrollView.backgroundColor = UIColor.clearColor;
    webView.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    webView.scrollView.bounces = NO;
    webView.navigationDelegate = self;
    [self.view addSubview:webView];
    [NSLayoutConstraint activateConstraints:@[
        [webView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [webView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [webView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [webView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
    self.webView = webView;

    if (self.htmlURL && self.bundleURL) {
        [webView loadFileURL:self.htmlURL allowingReadAccessToURL:self.bundleURL];
    } else {
        NSLog(@"[ExodusOverlay] Resource bundle or overlay.html is missing.");
    }
}

- (BOOL)prefersStatusBarHidden {
    return NO;
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAllButUpsideDown;
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    self.pageLoaded = YES;
    if (self.shouldUnlockWhenReady) {
        self.shouldUnlockWhenReady = NO;
        [self unlockWallet];
    }
}

- (void)webView:(WKWebView *)webView
decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
        decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    NSURL *url = navigationAction.request.URL;
    NSString *bundlePath = self.bundleURL.path.stringByStandardizingPath;
    NSString *candidatePath = url.path.stringByStandardizingPath;
    BOOL insideBundle = url.isFileURL &&
        ([candidatePath isEqualToString:bundlePath] ||
         [candidatePath hasPrefix:[bundlePath stringByAppendingString:@"/"]]);
    decisionHandler(insideBundle ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}

- (BOOL)isTrustedMessage:(WKScriptMessage *)message {
    if (!message.frameInfo.isMainFrame || !message.frameInfo.request.URL.isFileURL || !self.htmlURL) {
        return NO;
    }
    NSString *source = message.frameInfo.request.URL.path.stringByStandardizingPath;
    NSString *expected = self.htmlURL.path.stringByStandardizingPath;
    return [source isEqualToString:expected];
}

- (void)userContentController:(WKUserContentController *)userContentController
       didReceiveScriptMessage:(WKScriptMessage *)message
                 replyHandler:(void (^)(id _Nullable reply, NSString * _Nullable errorMessage))replyHandler {
    if (![self isTrustedMessage:message] || ![message.body isKindOfClass:NSDictionary.class]) {
        OJSendReply(replyHandler, OJReply(NO, nil, @"The wallet bridge rejected this request."));
        return;
    }

    NSDictionary *body = (NSDictionary *)message.body;
    NSString *operation = [body[@"operation"] isKindOfClass:NSString.class] ? body[@"operation"] : @"";
    if ([operation isEqualToString:@"getWallet"]) {
        [self readWalletWithReply:replyHandler];
    } else if ([operation isEqualToString:@"createWallet"]) {
        [self createWalletFromMessage:body reply:replyHandler];
    } else if ([operation isEqualToString:@"authorizeTransaction"]) {
        [self authorizeTransactionWithReply:replyHandler];
    } else if ([operation isEqualToString:@"cancelAuthorization"]) {
        [self cancelAuthorization:body[@"ticket"]];
        OJSendReply(replyHandler, OJReply(YES, nil, nil));
    } else if ([operation isEqualToString:@"rpc"]) {
        [self performReadRPCFromMessage:body reply:replyHandler];
    } else if ([operation isEqualToString:@"broadcastTransaction"]) {
        [self broadcastTransactionFromMessage:body reply:replyHandler];
    } else if ([operation isEqualToString:@"close"]) {
        OJSendReply(replyHandler, OJReply(YES, nil, nil));
        dispatch_async(dispatch_get_main_queue(), ^{ [self closeOverlay]; });
    } else {
        OJSendReply(replyHandler, OJReply(NO, nil, @"Unsupported wallet operation."));
    }
}

- (void)readWalletWithReply:(void (^)(id _Nullable reply, NSString * _Nullable errorMessage))replyHandler {
    NSString *faceIDUsage = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSFaceIDUsageDescription"];
    if (![faceIDUsage isKindOfClass:NSString.class] || faceIDUsage.length == 0) {
        OJSendReply(replyHandler, OJReply(NO, nil, @"Add NSFaceIDUsageDescription to the host app before signing. Wallet stays locked."));
        return;
    }
    dispatch_async(self.walletQueue, ^{
        LAContext *context = [[LAContext alloc] init];
        context.localizedReason = @"Unlock the disposable Sepolia test wallet";
        context.interactionNotAllowed = NO;

        NSDictionary *query = @{
            (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecAttrService: OJKeychainService,
            (__bridge id)kSecAttrAccount: OJKeychainAccount,
            (__bridge id)kSecReturnData: @YES,
            (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
            (__bridge id)kSecUseAuthenticationContext: context
        };
        CFTypeRef result = NULL;
        OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
        if (status == errSecItemNotFound) {
            OJSendReply(replyHandler, OJReply(YES, @{@"notFound": @YES}, nil));
            return;
        }
        if (status != errSecSuccess || !result) {
            OJSendReply(replyHandler, OJReply(NO, nil, @"Wallet unlock failed or was cancelled. The wallet remains locked."));
            return;
        }

        NSData *secretData = CFBridgingRelease(result);
        NSString *mnemonic = [[NSString alloc] initWithData:secretData encoding:NSUTF8StringEncoding];
        if (mnemonic.length == 0) {
            OJSendReply(replyHandler, OJReply(NO, nil, @"The test wallet record is unreadable. No transaction can be authorized."));
            return;
        }
        OJSendReply(replyHandler, OJReply(YES, @{@"mnemonic": mnemonic}, nil));
    });
}

- (void)createWalletFromMessage:(NSDictionary *)body
                           reply:(void (^)(id _Nullable reply, NSString * _Nullable errorMessage))replyHandler {
    NSString *mnemonic = [body[@"mnemonic"] isKindOfClass:NSString.class] ? body[@"mnemonic"] : nil;
    NSRegularExpression *phrasePattern = [NSRegularExpression regularExpressionWithPattern:@"^[a-z]+(?: [a-z]+){11}$"
                                                                                   options:0
                                                                                     error:nil];
    NSRange phraseRange = NSMakeRange(0, mnemonic.length);
    if (!mnemonic || mnemonic.length > 180 ||
        [phrasePattern numberOfMatchesInString:mnemonic options:0 range:phraseRange] != 1) {
        OJSendReply(replyHandler, OJReply(NO, nil, @"Wallet creation failed. A new local test wallet is required."));
        return;
    }

    NSData *secretData = [mnemonic dataUsingEncoding:NSUTF8StringEncoding];
    dispatch_async(self.walletQueue, ^{
        CFErrorRef accessError = NULL;
        SecAccessControlRef access = SecAccessControlCreateWithFlags(
            kCFAllocatorDefault,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAccessControlUserPresence,
            &accessError
        );
        if (!access) {
            if (accessError) CFRelease(accessError);
            OJSendReply(replyHandler, OJReply(NO, nil, @"Device-only Keychain protection is unavailable. Wallet creation stopped."));
            return;
        }

        NSDictionary *item = @{
            (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecAttrService: OJKeychainService,
            (__bridge id)kSecAttrAccount: OJKeychainAccount,
            (__bridge id)kSecAttrAccessControl: (__bridge id)access,
            (__bridge id)kSecValueData: secretData
        };
        OSStatus status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
        CFRelease(access);
        if (accessError) CFRelease(accessError);
        if (status == errSecSuccess) {
            OJSendReply(replyHandler, OJReply(YES, nil, nil));
        } else if (status == errSecDuplicateItem) {
            OJSendReply(replyHandler, OJReply(NO, nil, @"A wallet record already exists. It was not replaced."));
        } else {
            OJSendReply(replyHandler, OJReply(NO, nil, @"Secure wallet storage failed. No wallet was saved."));
        }
    });
}

- (void)authorizeTransactionWithReply:(void (^)(id _Nullable reply, NSString * _Nullable errorMessage))replyHandler {
    NSString *faceIDUsage = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSFaceIDUsageDescription"];
    if (![faceIDUsage isKindOfClass:NSString.class] || faceIDUsage.length == 0) {
        OJSendReply(replyHandler, OJReply(NO, nil, @"Add NSFaceIDUsageDescription to the host app before signing. Nothing was signed or sent."));
        return;
    }
    LAContext *context = [[LAContext alloc] init];
    context.localizedReason = @"Authorize this Sepolia test transaction";
    context.interactionNotAllowed = NO;
    NSError *availabilityError = nil;
    if (![context canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&availabilityError]) {
        OJSendReply(replyHandler, OJReply(NO, nil, @"Face ID or device passcode authentication is unavailable. Nothing was signed or sent."));
        return;
    }

    [context evaluatePolicy:LAPolicyDeviceOwnerAuthentication
            localizedReason:@"Authorize this Sepolia test transaction"
                      reply:^(BOOL success, NSError * _Nullable error) {
        if (!success) {
            OJSendReply(replyHandler, OJReply(NO, nil, @"Authentication failed or was cancelled. Nothing was signed or sent."));
            return;
        }

        NSString *ticket = NSUUID.UUID.UUIDString;
        dispatch_async(self.walletQueue, ^{
            self.authorizationTickets[ticket] = [NSDate dateWithTimeIntervalSinceNow:45.0];
            OJSendReply(replyHandler, OJReply(YES, @{@"ticket": ticket}, nil));
        });
    }];
}

- (void)cancelAuthorization:(id)ticketValue {
    if (![ticketValue isKindOfClass:NSString.class]) return;
    dispatch_async(self.walletQueue, ^{
        [self.authorizationTickets removeObjectForKey:(NSString *)ticketValue];
    });
}

- (BOOL)consumeAuthorizationTicket:(id)ticketValue {
    if (![ticketValue isKindOfClass:NSString.class]) return NO;
    NSString *ticket = (NSString *)ticketValue;
    NSDate *expiration = self.authorizationTickets[ticket];
    [self.authorizationTickets removeObjectForKey:ticket];
    return expiration && [expiration timeIntervalSinceNow] > 0;
}

- (void)performReadRPCFromMessage:(NSDictionary *)body
                             reply:(void (^)(id _Nullable reply, NSString * _Nullable errorMessage))replyHandler {
    NSString *method = [body[@"method"] isKindOfClass:NSString.class] ? body[@"method"] : nil;
    NSSet<NSString *> *allowedMethods = [NSSet setWithArray:@[
        @"eth_chainId", @"eth_getBalance", @"eth_gasPrice",
        @"eth_estimateGas", @"eth_getTransactionCount"
    ]];
    NSArray *params = [body[@"params"] isKindOfClass:NSArray.class] ? body[@"params"] : nil;
    if (!method || ![allowedMethods containsObject:method] || !params || params.count > 4) {
        OJSendReply(replyHandler, OJReply(NO, nil, @"The Sepolia RPC request was rejected."));
        return;
    }
    NSError *serializationError = nil;
    NSData *paramsData = [NSJSONSerialization dataWithJSONObject:params options:0 error:&serializationError];
    if (!paramsData || paramsData.length > 8192) {
        OJSendReply(replyHandler, OJReply(NO, nil, @"The Sepolia RPC request was too large."));
        return;
    }

    [self performRPCMethod:method params:params completion:^(id result, NSString *error) {
        if (!result) {
            OJSendReply(replyHandler, OJReply(NO, nil, error ?: @"Sepolia RPC is unavailable."));
        } else {
            OJSendReply(replyHandler, OJReply(YES, @{@"result": result}, nil));
        }
    }];
}

- (void)broadcastTransactionFromMessage:(NSDictionary *)body
                                    reply:(void (^)(id _Nullable reply, NSString * _Nullable errorMessage))replyHandler {
    NSString *rawTransaction = [body[@"rawTransaction"] isKindOfClass:NSString.class] ? body[@"rawTransaction"] : nil;
    id ticket = body[@"ticket"];
    NSRegularExpression *transactionPattern = [NSRegularExpression regularExpressionWithPattern:@"^0x[0-9a-fA-F]+$"
                                                                                         options:0
                                                                                           error:nil];
    BOOL validEncoding = rawTransaction.length >= 20 && rawTransaction.length <= 8194 &&
        [transactionPattern numberOfMatchesInString:rawTransaction options:0 range:NSMakeRange(0, rawTransaction.length)] == 1;
    dispatch_async(self.walletQueue, ^{
        if (![self consumeAuthorizationTicket:ticket]) {
            OJSendReply(replyHandler, OJReply(NO, nil, @"Transaction authentication is missing or expired. Nothing was sent."));
            return;
        }
        if (!validEncoding) {
            OJSendReply(replyHandler, OJReply(NO, nil, @"The signed transaction encoding was rejected."));
            return;
        }

        [self performRPCMethod:@"eth_sendRawTransaction"
                        params:@[rawTransaction]
                    completion:^(id result, NSString *error) {
            if (![result isKindOfClass:NSString.class] || ![(NSString *)result hasPrefix:@"0x"]) {
                OJSendReply(replyHandler, OJReply(NO, nil, error ?: @"Sepolia did not return a transaction hash."));
                return;
            }
            OJSendReply(replyHandler, OJReply(YES, @{@"transactionHash": result}, nil));
        }];
    });
}

- (void)performRPCMethod:(NSString *)method
                  params:(NSArray *)params
              completion:(void (^)(id result, NSString *error))completion {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:OJSepoliaRPC]
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:20.0];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    NSDictionary *payload = @{@"jsonrpc": @"2.0", @"id": @1, @"method": method, @"params": params};
    NSError *encodingError = nil;
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&encodingError];
    if (!request.HTTPBody) {
        completion(nil, @"The Sepolia request could not be encoded.");
        return;
    }

    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request
                                                 completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error || !data || ![response isKindOfClass:NSHTTPURLResponse.class] ||
            ((NSHTTPURLResponse *)response).statusCode < 200 || ((NSHTTPURLResponse *)response).statusCode >= 300) {
            completion(nil, @"Sepolia RPC is unavailable. Check the connection and retry.");
            return;
        }

        NSError *jsonError = nil;
        id json = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingFragmentsAllowed error:&jsonError];
        if (![json isKindOfClass:NSDictionary.class]) {
            completion(nil, @"Sepolia returned an unreadable response.");
            return;
        }
        NSDictionary *responseObject = (NSDictionary *)json;
        if ([responseObject[@"error"] isKindOfClass:NSDictionary.class]) {
            NSString *message = [responseObject[@"error"][@"message"] isKindOfClass:NSString.class]
                ? responseObject[@"error"][@"message"] : nil;
            NSString *safeMessage = message.length > 0 ? [message substringToIndex:MIN(message.length, 160)] : @"request rejected";
            completion(nil, [NSString stringWithFormat:@"Sepolia RPC rejected the request: %@", safeMessage]);
            return;
        }
        id result = responseObject[@"result"];
        if (!result || result == NSNull.null) {
            completion(nil, @"Sepolia returned no result.");
            return;
        }
        completion(result, nil);
    }];
    [task resume];
}

- (void)unlockWallet {
    if (!self.pageLoaded) {
        self.shouldUnlockWhenReady = YES;
        return;
    }
    [self.webView evaluateJavaScript:@"window.unlockWallet && window.unlockWallet();" completionHandler:nil];
}

- (void)lockWallet {
    self.shouldUnlockWhenReady = NO;
    [self.webView evaluateJavaScript:@"window.lockWallet && window.lockWallet();" completionHandler:nil];
    dispatch_async(self.walletQueue, ^{ [self.authorizationTickets removeAllObjects]; });
}

- (void)closeOverlay {
    [[NSNotificationCenter defaultCenter] postNotificationName:@"ExodusOverlayCloseRequested" object:nil];
}

@end

@interface OJOverlayManager : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIWindow *overlayWindow;
@property (nonatomic, weak) UIWindow *hostWindow;
@property (nonatomic, strong) OJOverlayController *controller;
@property (nonatomic, strong) NSHashTable<UIWindow *> *installedWindows;
@property (nonatomic) BOOL visible;
+ (instancetype)sharedManager;
- (void)install;
- (UIWindow *)activeHostWindow;
- (void)attachGestureToHostWindow;
- (void)applicationDidBecomeActive:(NSNotification *)notification;
- (void)closeOverlayRequested:(NSNotification *)notification;
- (void)hostWindowDidBecomeKey:(NSNotification *)notification;
- (void)applicationWillResignActive:(NSNotification *)notification;
- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture;
- (void)openOverlay;
- (void)closeOverlay;
@end

@implementation OJOverlayManager

+ (instancetype)sharedManager {
    static OJOverlayManager *manager;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ manager = [[OJOverlayManager alloc] init]; });
    return manager;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _installedWindows = [NSHashTable weakObjectsHashTable];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(applicationDidBecomeActive:)
                                                     name:UIApplicationDidBecomeActiveNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(applicationWillResignActive:)
                                                     name:UIApplicationWillResignActiveNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(closeOverlayRequested:)
                                                     name:@"ExodusOverlayCloseRequested"
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(hostWindowDidBecomeKey:)
                                                     name:UIWindowDidBecomeKeyNotification
                                                   object:nil];
    }
    return self;
}

- (void)install {
    dispatch_async(dispatch_get_main_queue(), ^{ [self attachGestureToHostWindow]; });
}

- (UIWindow *)activeHostWindow {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        if (windowScene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in windowScene.windows) {
            if (window != self.overlayWindow && window.isKeyWindow && window.rootViewController) return window;
        }
        for (UIWindow *window in windowScene.windows) {
            if (window != self.overlayWindow && !window.hidden && window.rootViewController) return window;
        }
    }
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window != self.overlayWindow && window.isKeyWindow && window.rootViewController) return window;
    }
    return nil;
}

- (void)attachGestureToHostWindow {
    UIWindow *host = [self activeHostWindow];
    if (!host || [self.installedWindows containsObject:host]) return;
    self.hostWindow = host;
    UILongPressGestureRecognizer *gesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                                                           action:@selector(handleLongPress:)];
    gesture.name = OJGestureName;
    gesture.numberOfTouchesRequired = 2;
    gesture.minimumPressDuration = 0.45;
    gesture.allowableMovement = 24.0;
    gesture.cancelsTouchesInView = NO;
    gesture.delaysTouchesBegan = NO;
    gesture.delegate = self;
    [host addGestureRecognizer:gesture];
    [self.installedWindows addObject:host];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    [self attachGestureToHostWindow];
}

- (void)closeOverlayRequested:(NSNotification *)notification {
    [self closeOverlay];
}

- (void)hostWindowDidBecomeKey:(NSNotification *)notification {
    UIWindow *window = [notification.object isKindOfClass:UIWindow.class] ? notification.object : nil;
    if (window && window != self.overlayWindow) [self attachGestureToHostWindow];
}

- (void)applicationWillResignActive:(NSNotification *)notification {
    if (self.visible) [self closeOverlay];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.visible ? [self closeOverlay] : [self openOverlay];
    }
}

- (void)createOverlayWindowIfNeeded {
    if (self.overlayWindow) return;
    UIWindow *host = self.hostWindow ?: [self activeHostWindow];
    self.hostWindow = host;
    if (host.windowScene) {
        self.overlayWindow = [[UIWindow alloc] initWithWindowScene:host.windowScene];
    } else {
        self.overlayWindow = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    }
    self.overlayWindow.windowLevel = UIWindowLevelNormal + 1.0;
    self.overlayWindow.backgroundColor = UIColor.clearColor;
    self.overlayWindow.opaque = NO;
    self.overlayWindow.hidden = YES;
    self.controller = [[OJOverlayController alloc] init];
    self.overlayWindow.rootViewController = self.controller;
}

- (void)openOverlay {
    [self attachGestureToHostWindow];
    if (!self.hostWindow) return;
    [self createOverlayWindowIfNeeded];
    self.visible = YES;
    self.overlayWindow.alpha = 0.0;
    self.overlayWindow.hidden = NO;
    [self.overlayWindow makeKeyAndVisible];
    [self.controller unlockWallet];
    [UIView animateWithDuration:0.22
                          delay:0
         usingSpringWithDamping:0.92
          initialSpringVelocity:0.45
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{ self.overlayWindow.alpha = 1.0; }
                     completion:nil];
}

- (void)closeOverlay {
    if (!self.visible) return;
    self.visible = NO;
    [self.controller lockWallet];
    [UIView animateWithDuration:0.16 animations:^{ self.overlayWindow.alpha = 0.0; } completion:^(BOOL finished) {
        self.overlayWindow.hidden = YES;
        self.overlayWindow.alpha = 1.0;
        UIWindow *host = self.hostWindow ?: [self activeHostWindow];
        [host makeKeyWindow];
        [self attachGestureToHostWindow];
    }];
}

@end

__attribute__((constructor)) static void OJInitializeOverlay(void) {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:OJTargetBundleIdentifier]) return;
        dispatch_async(dispatch_get_main_queue(), ^{ [[OJOverlayManager sharedManager] install]; });
    }
}
