#import "SiteSearch.h"

// Within a rank DPSiteMatching takes the first site, so each group runs from most to least used.
static NSDictionary<NSString *, NSArray *> *DPCatalogGroups(NSArray<NSString *> **order) {
    *order = @[ @"Popular", @"AI", @"Search", @"Video & Music", @"Social", @"Shopping", @"Developer", @"Work & Design", @"Reference & Travel" ];
    return @{
        @"Popular" : @[
            @[ @"youtube", @"YouTube", @"yt", @"https://www.youtube.com/results?search_query=%s", @"#FF0000" ],
            @[ @"google", @"Google", @"g", @"https://www.google.com/search?q=%s", @"#4285F4" ],
            @[ @"github", @"GitHub", @"gh", @"https://github.com/search?q=%s" ],
            @[ @"google-maps", @"Google Maps", @"maps", @"https://maps.google.com/maps?q=%s", @"#34A853" ],
            @[ @"reddit", @"Reddit", @"r", @"https://www.reddit.com/search/?q=%s", @"#FF4500" ],
            @[ @"x", @"X", @"x", @"https://x.com/search?q=%s" ],
            @[ @"wikipedia", @"Wikipedia", @"w", @"https://en.wikipedia.org/w/index.php?search=%s" ],
            @[ @"amazon", @"Amazon", @"a", @"https://www.amazon.com/s?k=%s", @"#FF9900" ],
        ],
        // Gemini, Copilot, DeepSeek, Kimi and Qwen aren't here because they open an empty chat, whatever the address asks.
        @"AI" : @[
            @[ @"chatgpt", @"ChatGPT", @"gpt", @"https://chatgpt.com/?q=%s", @"#10A37F" ],
            @[ @"claude", @"Claude", @"cl", @"https://claude.ai/new?q=%s", @"#D97757" ],
            @[ @"perplexity", @"Perplexity", @"pp", @"https://www.perplexity.ai/search?q=%s", @"#20808D" ],
            @[ @"google-ai-mode", @"Google AI Mode", @"ai", @"https://www.google.com/search?udm=50&q=%s", @"#4285F4" ],
            @[ @"grok", @"Grok", @"grok", @"https://grok.com/?q=%s" ],
            @[ @"mistral", @"Mistral", @"mis", @"https://chat.mistral.ai/chat?q=%s", @"#FA500F" ],
            @[ @"t3-chat", @"T3 Chat", @"t3", @"https://t3.chat/new?q=%s", @"#A23B67" ],
            @[ @"duck-ai", @"Duck.ai", @"dai", @"https://duck.ai/?ia=chat&q=%s", @"#DE5833" ],
        ],
        @"Search" : @[
            @[ @"google-images", @"Google Images", @"img", @"https://www.google.com/search?udm=2&q=%s", @"#4285F4" ],
            @[ @"google-news", @"Google News", @"news", @"https://news.google.com/search?q=%s", @"#4285F4" ],
            @[ @"google-scholar", @"Google Scholar", @"scholar", @"https://scholar.google.com/scholar?q=%s", @"#4285F4" ],
            @[ @"duckduckgo", @"DuckDuckGo", @"ddg, duck", @"https://duckduckgo.com/?q=%s", @"#DE5833" ],
            @[ @"kagi", @"Kagi", @"k", @"https://kagi.com/search?q=%s", @"#FFB319" ],
            @[ @"brave", @"Brave Search", @"brave", @"https://search.brave.com/search?q=%s", @"#FB542B" ],
            @[ @"bing", @"Bing", @"b", @"https://www.bing.com/search?q=%s", @"#008373" ],
            @[ @"yahoo-japan", @"Yahoo! Japan", @"yj", @"https://search.yahoo.co.jp/search?p=%s", @"#FF0033" ],
            @[ @"wolfram-alpha", @"WolframAlpha", @"wa", @"https://www.wolframalpha.com/input?i=%s", @"#DD1100" ],
        ],
        @"Video & Music" : @[
            @[ @"netflix", @"Netflix", @"nf", @"https://www.netflix.com/search?q=%s", @"#E50914" ],
            @[ @"spotify", @"Spotify", @"sp", @"https://open.spotify.com/search/%s", @"#1DB954" ],
            @[ @"youtube-music", @"YouTube Music", @"ytm", @"https://music.youtube.com/search?q=%s", @"#FF0000" ],
            @[ @"apple-music", @"Apple Music", @"am", @"https://music.apple.com/search?term=%s", @"#FA243C" ],
            @[ @"twitch", @"Twitch", @"tw", @"https://www.twitch.tv/search?term=%s", @"#9146FF" ],
            @[ @"soundcloud", @"SoundCloud", @"sc", @"https://soundcloud.com/search?q=%s", @"#FF5500" ],
            @[ @"imdb", @"IMDb", @"im", @"https://www.imdb.com/find/?q=%s", @"#F5C518" ],
            @[ @"letterboxd", @"Letterboxd", @"lb", @"https://letterboxd.com/search/%s/", @"#00C030" ],
            @[ @"bilibili", @"Bilibili", @"bili", @"https://search.bilibili.com/all?keyword=%s", @"#00AEEC" ],
            @[ @"niconico", @"Niconico", @"nico", @"https://www.nicovideo.jp/search/%s" ],
        ],
        @"Social" : @[
            @[ @"linkedin", @"LinkedIn", @"li", @"https://www.linkedin.com/search/results/all/?keywords=%s", @"#0A66C2" ],
            @[ @"instagram", @"Instagram", @"ig", @"https://www.instagram.com/explore/search/keyword/?q=%s", @"#E1306C" ],
            @[ @"hacker-news", @"Hacker News", @"hn", @"https://hn.algolia.com/?q=%s", @"#FF6600" ],
            @[ @"facebook", @"Facebook", @"fb", @"https://www.facebook.com/search/top/?q=%s", @"#0866FF" ],
            @[ @"threads", @"Threads", @"th", @"https://www.threads.com/search?q=%s" ],
            @[ @"bluesky", @"Bluesky", @"bsky", @"https://bsky.app/search?q=%s", @"#0085FF" ],
            @[ @"tiktok", @"TikTok", @"tt", @"https://www.tiktok.com/search?q=%s", @"#FE2C55" ],
            @[ @"pinterest", @"Pinterest", @"pin", @"https://www.pinterest.com/search/pins/?q=%s", @"#E60023" ],
            @[ @"product-hunt", @"Product Hunt", @"ph", @"https://www.producthunt.com/search?q=%s", @"#DA552F" ],
            @[ @"quora", @"Quora", @"q", @"https://www.quora.com/search?q=%s", @"#B92B27" ],
            @[ @"lihkg", @"LIHKG", @"lih", @"https://lihkg.com/search?q=%s", @"#F0B429" ],
        ],
        @"Shopping" : @[
            @[ @"ebay", @"eBay", @"eb", @"https://www.ebay.com/sch/i.html?_nkw=%s", @"#E53238" ],
            @[ @"etsy", @"Etsy", @"et", @"https://www.etsy.com/search?q=%s", @"#F1641E" ],
            @[ @"walmart", @"Walmart", @"wm", @"https://www.walmart.com/search?q=%s", @"#0053E2" ],
            @[ @"target", @"Target", @"tg", @"https://www.target.com/s?searchTerm=%s", @"#CC0000" ],
            @[ @"best-buy", @"Best Buy", @"bb", @"https://www.bestbuy.com/site/searchpage.jsp?st=%s", @"#0046BE" ],
            @[ @"amazon-japan", @"Amazon Japan", @"aj", @"https://www.amazon.co.jp/s?k=%s", @"#FF9900" ],
            @[ @"amazon-uk", @"Amazon UK", @"auk", @"https://www.amazon.co.uk/s?k=%s", @"#FF9900" ],
            @[ @"rakuten", @"Rakuten", @"rk", @"https://search.rakuten.co.jp/search/mall/%s/", @"#BF0000" ],
            @[ @"mercari", @"Mercari", @"mer", @"https://jp.mercari.com/search?keyword=%s", @"#FF0211" ],
            @[ @"taobao", @"Taobao", @"tb", @"https://s.taobao.com/search?q=%s", @"#FF5000" ],
            @[ @"hktvmall", @"HKTVmall", @"hktv", @"https://www.hktvmall.com/hktv/en/search_a?keyword=%s", @"#73BE28" ],
            @[ @"price-hk", @"Price.com.hk", @"price", @"https://www.price.com.hk/search.php?g=A&q=%s", @"#E8541E" ],
        ],
        @"Developer" : @[
            @[ @"stack-overflow", @"Stack Overflow", @"so", @"https://stackoverflow.com/search?q=%s", @"#F48024" ],
            @[ @"mdn", @"MDN Web Docs", @"mdn", @"https://developer.mozilla.org/en-US/search?q=%s" ],
            @[ @"npm", @"npm", @"npm", @"https://www.npmjs.com/search?q=%s", @"#CB3837" ],
            @[ @"apple-developer", @"Apple Developer", @"ad", @"https://developer.apple.com/search/?q=%s" ],
            @[ @"hugging-face", @"Hugging Face", @"hf", @"https://huggingface.co/models?search=%s", @"#FF9D00" ],
            @[ @"pypi", @"PyPI", @"py", @"https://pypi.org/search/?q=%s", @"#3775A9" ],
            @[ @"crates", @"crates.io", @"crates", @"https://crates.io/search?q=%s", @"#264323" ],
            @[ @"docker-hub", @"Docker Hub", @"docker", @"https://hub.docker.com/search?q=%s", @"#1D63ED" ],
            @[ @"gitlab", @"GitLab", @"gl", @"https://gitlab.com/search?search=%s", @"#FC6D26" ],
            @[ @"can-i-use", @"Can I use", @"ciu", @"https://caniuse.com/?search=%s", @"#C75000" ],
        ],
        @"Work & Design" : @[
            @[ @"gmail", @"Gmail", @"gm", @"https://mail.google.com/mail/#search/%s", @"#EA4335" ],
            @[ @"google-drive", @"Google Drive", @"drive", @"https://drive.google.com/drive/search?q=%s", @"#1FA463" ],
            @[ @"google-calendar", @"Google Calendar", @"cal", @"https://calendar.google.com/calendar/r/search?q=%s", @"#4285F4" ],
            @[ @"dropbox", @"Dropbox", @"db", @"https://www.dropbox.com/search/personal?query=%s", @"#0061FF" ],
            @[ @"figma-community", @"Figma Community", @"fig", @"https://www.figma.com/community/search?query=%s", @"#A259FF" ],
            @[ @"google-fonts", @"Google Fonts", @"fonts", @"https://fonts.google.com/?query=%s", @"#4285F4" ],
            @[ @"unsplash", @"Unsplash", @"un", @"https://unsplash.com/s/photos/%s" ],
            @[ @"dribbble", @"Dribbble", @"dr", @"https://dribbble.com/search/%s", @"#EA4C89" ],
        ],
        @"Reference & Travel" : @[
            @[ @"google-translate", @"Google Translate", @"tr", @"https://translate.google.com/?sl=auto&op=translate&text=%s", @"#4285F4" ],
            @[ @"merriam-webster", @"Merriam-Webster", @"mw", @"https://www.merriam-webster.com/dictionary/%s", @"#305F7A" ],
            @[ @"jisho", @"Jisho", @"ji", @"https://jisho.org/search/%s", @"#47DB27" ],
            @[ @"goodreads", @"Goodreads", @"gr", @"https://www.goodreads.com/search?q=%s", @"#7A5C3E" ],
            @[ @"arxiv", @"arXiv", @"ar", @"https://arxiv.org/search/?query=%s&searchtype=all", @"#B31B1B" ],
            @[ @"internet-archive", @"Internet Archive", @"ia", @"https://archive.org/search?query=%s" ],
            @[ @"apple-maps", @"Apple Maps", @"amaps", @"https://maps.apple.com/?q=%s", @"#30B15A" ],
            @[ @"booking", @"Booking.com", @"bk", @"https://www.booking.com/searchresults.html?ss=%s", @"#003B95" ],
            @[ @"tripadvisor", @"Tripadvisor", @"ta", @"https://www.tripadvisor.com/Search?q=%s", @"#00AA6C" ],
            @[ @"openrice", @"OpenRice", @"or", @"https://www.openrice.com/en/hongkong/restaurants?whatwhere=%s", @"#F5B800" ],
        ],
    };
}

NSArray<DPSite *> *DPCatalogSites(void) {
    NSArray<NSString *> *order;
    NSDictionary<NSString *, NSArray *> *groups = DPCatalogGroups(&order);
    NSMutableArray<DPSite *> *sites = [NSMutableArray new];
    for (NSString *group in order)
        for (NSArray<NSString *> *entry in groups[group]) {
            DPSite *site = [DPSite new];
            site.identifier = entry[0];
            site.name = entry[1];
            site.shortcut = entry[2];
            site.url = entry[3];
            site.hex = entry.count > 4 ? entry[4] : nil;
            site.group = group;
            [sites addObject:site];
        }
    return sites;
}
