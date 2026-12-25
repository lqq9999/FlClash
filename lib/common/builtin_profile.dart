/// The fallback profile offered in the add menu: a plain mihomo config
/// that runs as-is (DIRECT only) and picks up the extra nodes a profile
/// includes, through `include-all-proxies` on every group and the region
/// groups' name filters. The GEOSITE/GEOIP rules use the databases
/// bundled with the app, so nothing downloads on first run.
const builtinProfileLabel = '内置保底配置';

const builtinProfileYaml = r'''
# 内置保底配置：不用填任何东西就能选中运行（默认直连）。
# 在配置页长按这个配置，勾选「包含额外节点」后，
# 你添加的节点会自动进下面的策略组，地区组按名字自动归组。
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
ipv6: true
unified-delay: true
tcp-concurrent: true
profile:
  store-selected: true
  store-fake-ip: true
dns:
  enable: true
  ipv6: true
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  fake-ip-filter:
    - '+.lan'
    - '+.local'
    - '+.stun.*.*'
    - '*.msftconnecttest.com'
    - '*.msftncsi.com'
  default-nameserver:
    - 223.5.5.5
    - 119.29.29.29
  nameserver:
    - 223.5.5.5
    - 119.29.29.29
    - https://dns.alidns.com/dns-query
    - https://doh.pub/dns-query
  proxy-server-nameserver:
    - 223.5.5.5
    - 119.29.29.29
proxies: []
proxy-groups:
  - name: 🚀 节点选择
    type: select
    proxies:
      - ♻️ 自动选择
      - 🇭🇰 香港节点
      - 🇹🇼 台湾节点
      - 🇯🇵 日本节点
      - 🇸🇬 新加坡节点
      - 🇺🇸 美国节点
      - DIRECT
    include-all-proxies: true
  - name: ♻️ 自动选择
    type: url-test
    proxies:
      - DIRECT
    include-all-proxies: true
    url: https://cp.cloudflare.com/generate_204
    interval: 300
    tolerance: 50
    lazy: true
  - name: 🤖 AI 服务
    type: select
    proxies:
      - 🚀 节点选择
      - 🇭🇰 香港节点
      - 🇹🇼 台湾节点
      - 🇯🇵 日本节点
      - 🇸🇬 新加坡节点
      - 🇺🇸 美国节点
      - DIRECT
  - name: 📺 国外媒体
    type: select
    proxies:
      - 🚀 节点选择
      - 🇭🇰 香港节点
      - 🇹🇼 台湾节点
      - 🇯🇵 日本节点
      - 🇸🇬 新加坡节点
      - 🇺🇸 美国节点
      - DIRECT
  - name: ✈️ Telegram
    type: select
    proxies:
      - 🚀 节点选择
      - 🇭🇰 香港节点
      - 🇹🇼 台湾节点
      - 🇯🇵 日本节点
      - 🇸🇬 新加坡节点
      - 🇺🇸 美国节点
      - DIRECT
  - name: 🐦 社交媒体
    type: select
    proxies:
      - 🚀 节点选择
      - 🇭🇰 香港节点
      - 🇹🇼 台湾节点
      - 🇯🇵 日本节点
      - 🇸🇬 新加坡节点
      - 🇺🇸 美国节点
      - DIRECT
  - name: 🇭🇰 香港节点
    type: url-test
    proxies:
      - DIRECT
    include-all-proxies: true
    filter: '(?i)香港|Hong Kong|HongKong|\bHK\b|🇭🇰'
    url: https://cp.cloudflare.com/generate_204
    interval: 300
    tolerance: 50
    lazy: true
  - name: 🇹🇼 台湾节点
    type: url-test
    proxies:
      - DIRECT
    include-all-proxies: true
    filter: '(?i)台湾|台灣|Taiwan|Taipei|\bTW\b|🇹🇼'
    url: https://cp.cloudflare.com/generate_204
    interval: 300
    tolerance: 50
    lazy: true
  - name: 🇯🇵 日本节点
    type: url-test
    proxies:
      - DIRECT
    include-all-proxies: true
    filter: '(?i)日本|Japan|Tokyo|Osaka|\bJP\b|🇯🇵'
    url: https://cp.cloudflare.com/generate_204
    interval: 300
    tolerance: 50
    lazy: true
  - name: 🇸🇬 新加坡节点
    type: url-test
    proxies:
      - DIRECT
    include-all-proxies: true
    filter: '(?i)新加坡|Singapore|\bSG\b|🇸🇬'
    url: https://cp.cloudflare.com/generate_204
    interval: 300
    tolerance: 50
    lazy: true
  - name: 🇺🇸 美国节点
    type: url-test
    proxies:
      - DIRECT
    include-all-proxies: true
    filter: '(?i)美国|美國|United States|America|Los Angeles|San Jose|Seattle|Ashburn|\bUS\b|🇺🇸'
    url: https://cp.cloudflare.com/generate_204
    interval: 300
    tolerance: 50
    lazy: true
  - name: 🐟 漏网之鱼
    type: select
    proxies:
      - 🚀 节点选择
      - DIRECT
rules:
  # 安卓包名分流（电脑上不匹配、自动跳过；直连 IP 的 App 也能分流）
  - PROCESS-NAME,org.telegram.messenger,✈️ Telegram
  - PROCESS-NAME,org.telegram.messenger.web,✈️ Telegram
  - PROCESS-NAME,org.thunderdog.challegram,✈️ Telegram
  - PROCESS-NAME,com.google.android.youtube,📺 国外媒体
  - PROCESS-NAME,com.google.android.apps.youtube.music,📺 国外媒体
  - PROCESS-NAME,com.netflix.mediaclient,📺 国外媒体
  - PROCESS-NAME,com.spotify.music,📺 国外媒体
  - PROCESS-NAME,com.openai.chatgpt,🤖 AI 服务
  - PROCESS-NAME,com.anthropic.claude,🤖 AI 服务
  - PROCESS-NAME,com.twitter.android,🐦 社交媒体
  - PROCESS-NAME,com.instagram.android,🐦 社交媒体
  - PROCESS-NAME,com.facebook.katana,🐦 社交媒体
  - PROCESS-NAME,com.facebook.orca,🐦 社交媒体
  - PROCESS-NAME,com.whatsapp,🐦 社交媒体
  - PROCESS-NAME,com.discord,🐦 社交媒体
  - PROCESS-NAME,com.reddit.frontpage,🐦 社交媒体
  - PROCESS-NAME,com.zhiliaoapp.musically,🐦 社交媒体
  - PROCESS-NAME,com.ss.android.ugc.trill,🐦 社交媒体
  - DOMAIN-SUFFIX,lan,DIRECT
  - DOMAIN-SUFFIX,local,DIRECT
  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve
  - IP-CIDR,100.64.0.0/10,DIRECT,no-resolve
  - IP-CIDR,169.254.0.0/16,DIRECT,no-resolve
  - IP-CIDR,0.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,224.0.0.0/4,DIRECT,no-resolve
  - IP-CIDR,240.0.0.0/4,DIRECT,no-resolve
  - IP-CIDR6,::1/128,DIRECT,no-resolve
  - IP-CIDR6,::/128,DIRECT,no-resolve
  - IP-CIDR6,fc00::/7,DIRECT,no-resolve
  - IP-CIDR6,fe80::/10,DIRECT,no-resolve
  - IP-CIDR6,ff00::/8,DIRECT,no-resolve
  - DOMAIN-SUFFIX,baidu.com,DIRECT
  - DOMAIN-SUFFIX,qq.com,DIRECT
  - DOMAIN-SUFFIX,tencent.com,DIRECT
  - DOMAIN-SUFFIX,taobao.com,DIRECT
  - DOMAIN-SUFFIX,tmall.com,DIRECT
  - DOMAIN-SUFFIX,jd.com,DIRECT
  - DOMAIN-SUFFIX,bilibili.com,DIRECT
  - DOMAIN-SUFFIX,alipay.com,DIRECT
  - DOMAIN-SUFFIX,163.com,DIRECT
  - DOMAIN-SUFFIX,zhihu.com,DIRECT
  - DOMAIN-SUFFIX,douyin.com,DIRECT
  - DOMAIN-SUFFIX,xiaohongshu.com,DIRECT
  - DOMAIN-SUFFIX,meituan.com,DIRECT
  - DOMAIN-SUFFIX,weibo.com,DIRECT
  - DOMAIN-SUFFIX,iqiyi.com,DIRECT
  - DOMAIN-SUFFIX,youku.com,DIRECT
  - DOMAIN-SUFFIX,mi.com,DIRECT
  - DOMAIN-SUFFIX,huawei.com,DIRECT
  - DOMAIN-SUFFIX,openai.com,🤖 AI 服务
  - DOMAIN-SUFFIX,chatgpt.com,🤖 AI 服务
  - DOMAIN-SUFFIX,oaistatic.com,🤖 AI 服务
  - DOMAIN-SUFFIX,oaiusercontent.com,🤖 AI 服务
  - DOMAIN-SUFFIX,anthropic.com,🤖 AI 服务
  - DOMAIN-SUFFIX,claude.ai,🤖 AI 服务
  - DOMAIN-SUFFIX,claude.com,🤖 AI 服务
  - DOMAIN,gemini.google.com,🤖 AI 服务
  - DOMAIN,aistudio.google.com,🤖 AI 服务
  - DOMAIN-SUFFIX,generativelanguage.googleapis.com,🤖 AI 服务
  - DOMAIN-SUFFIX,perplexity.ai,🤖 AI 服务
  - DOMAIN-SUFFIX,x.ai,🤖 AI 服务
  - DOMAIN-SUFFIX,grok.com,🤖 AI 服务
  - DOMAIN,copilot.microsoft.com,🤖 AI 服务
  - DOMAIN-SUFFIX,youtube.com,📺 国外媒体
  - DOMAIN-SUFFIX,youtu.be,📺 国外媒体
  - DOMAIN-SUFFIX,googlevideo.com,📺 国外媒体
  - DOMAIN-SUFFIX,ytimg.com,📺 国外媒体
  - DOMAIN-SUFFIX,netflix.com,📺 国外媒体
  - DOMAIN-SUFFIX,nflxvideo.net,📺 国外媒体
  - DOMAIN-SUFFIX,nflximg.net,📺 国外媒体
  - DOMAIN-SUFFIX,nflxext.com,📺 国外媒体
  - DOMAIN-SUFFIX,disneyplus.com,📺 国外媒体
  - DOMAIN-SUFFIX,disney-plus.net,📺 国外媒体
  - DOMAIN-SUFFIX,dssott.com,📺 国外媒体
  - DOMAIN-SUFFIX,spotify.com,📺 国外媒体
  - DOMAIN-SUFFIX,scdn.co,📺 国外媒体
  - DOMAIN-SUFFIX,hulu.com,📺 国外媒体
  - DOMAIN-SUFFIX,max.com,📺 国外媒体
  - DOMAIN-SUFFIX,primevideo.com,📺 国外媒体
  - DOMAIN-SUFFIX,twitch.tv,📺 国外媒体
  - DOMAIN-SUFFIX,ttvnw.net,📺 国外媒体
  - DOMAIN-SUFFIX,vimeo.com,📺 国外媒体
  - DOMAIN-SUFFIX,soundcloud.com,📺 国外媒体
  - DOMAIN-SUFFIX,telegram.org,✈️ Telegram
  - DOMAIN-SUFFIX,t.me,✈️ Telegram
  - DOMAIN-SUFFIX,telegram.me,✈️ Telegram
  - DOMAIN-SUFFIX,telegra.ph,✈️ Telegram
  - DOMAIN-SUFFIX,tdesktop.com,✈️ Telegram
  - DOMAIN-SUFFIX,twitter.com,🐦 社交媒体
  - DOMAIN-SUFFIX,x.com,🐦 社交媒体
  - DOMAIN-SUFFIX,twimg.com,🐦 社交媒体
  - DOMAIN-SUFFIX,t.co,🐦 社交媒体
  - DOMAIN-SUFFIX,instagram.com,🐦 社交媒体
  - DOMAIN-SUFFIX,cdninstagram.com,🐦 社交媒体
  - DOMAIN-SUFFIX,threads.net,🐦 社交媒体
  - DOMAIN-SUFFIX,facebook.com,🐦 社交媒体
  - DOMAIN-SUFFIX,fbcdn.net,🐦 社交媒体
  - DOMAIN-SUFFIX,messenger.com,🐦 社交媒体
  - DOMAIN-SUFFIX,whatsapp.com,🐦 社交媒体
  - DOMAIN-SUFFIX,whatsapp.net,🐦 社交媒体
  - DOMAIN-SUFFIX,discord.com,🐦 社交媒体
  - DOMAIN-SUFFIX,discord.gg,🐦 社交媒体
  - DOMAIN-SUFFIX,discordapp.com,🐦 社交媒体
  - DOMAIN-SUFFIX,reddit.com,🐦 社交媒体
  - DOMAIN-SUFFIX,redd.it,🐦 社交媒体
  - DOMAIN-SUFFIX,redditmedia.com,🐦 社交媒体
  - DOMAIN-SUFFIX,linkedin.com,🐦 社交媒体
  - DOMAIN-SUFFIX,pinterest.com,🐦 社交媒体
  - DOMAIN-SUFFIX,tiktok.com,🐦 社交媒体
  # Telegram 官方 IP 段（它常直连 IP、不走域名）
  - IP-CIDR,91.108.4.0/22,✈️ Telegram,no-resolve
  - IP-CIDR,91.108.8.0/22,✈️ Telegram,no-resolve
  - IP-CIDR,91.108.12.0/22,✈️ Telegram,no-resolve
  - IP-CIDR,91.108.16.0/22,✈️ Telegram,no-resolve
  - IP-CIDR,91.108.56.0/22,✈️ Telegram,no-resolve
  - IP-CIDR,149.154.160.0/20,✈️ Telegram,no-resolve
  - IP-CIDR,185.76.151.0/24,✈️ Telegram,no-resolve
  - IP-CIDR6,2001:b28:f23c::/48,✈️ Telegram,no-resolve
  - IP-CIDR6,2001:b28:f23d::/48,✈️ Telegram,no-resolve
  - IP-CIDR6,2001:b28:f23f::/48,✈️ Telegram,no-resolve
  - IP-CIDR6,2001:67c:4e8::/48,✈️ Telegram,no-resolve
  - IP-CIDR6,2a0a:f280:203::/48,✈️ Telegram,no-resolve
  # 国内域名/IP 直连（数据库随 App 自带，不用下载；GEOIP 的
  # no-resolve 只匹配直接连 IP 的流量，不为域名额外查 DNS）
  - GEOSITE,cn,DIRECT
  - GEOIP,CN,DIRECT,no-resolve
  - MATCH,🐟 漏网之鱼
''';
