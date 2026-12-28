import 'dart:async';

import 'exit_geo.dart';

/// One region a proxy name can be recognised as, for the flag shown
/// in front of its display name. Patterns follow the upstream filter
/// style: Chinese and English names and cities as plain words, the
/// two-letter code only between non-letters so it cannot bite into
/// an unrelated word.
class ProxyRegion {
  const ProxyRegion(this.code, this.label, this.continent, this.pattern);

  final String code;
  final String label;
  final String continent;
  final String pattern;

  RegExp get regex => RegExp(pattern, caseSensitive: false);

  String get flag => flagEmoji(code);
}

const proxyRegions = <ProxyRegion>[
  ProxyRegion('HK', '香港', '亚洲', r'港|(?<![a-z])hong\s*kong'),
  ProxyRegion(
    'TW',
    '台湾',
    '亚洲',
    r'台湾|台灣|台北|新北|彰化|(?<![a-z])taiwan|(?<![a-z])taipei',
  ),
  ProxyRegion(
    'JP',
    '日本',
    '亚洲',
    r'日本|东京|東京|大阪|埼玉|(?<![a-z])japan|(?<![a-z])tokyo|(?<![a-z])osaka',
  ),
  ProxyRegion('SG', '新加坡', '亚洲', r'新加坡|狮城|獅城|(?<![a-z])singapore'),
  ProxyRegion(
    'US',
    '美国',
    '美洲',
    r'美国|美國|美西|美东|美東|洛杉矶|洛杉磯|圣何塞|聖何塞|西雅图|西雅圖|硅谷|矽谷|纽约|紐約|芝加哥|达拉斯|達拉斯|亚特兰大|(?<![a-z])usa(?![a-z])|(?<![a-z])united\s*states|(?<![a-z])america|(?<![a-z])los\s*angeles|(?<![a-z])san\s*jose|(?<![a-z])seattle|(?<![a-z])new\s*york|(?<![a-z])atlanta|(?<![a-z])indiana',
  ),
  ProxyRegion(
    'KR',
    '韩国',
    '亚洲',
    r'韩国|韓國|首尔|首爾|(?<![a-z])south\s*korea|(?<![a-z])korea|(?<![a-z])seoul',
  ),
  ProxyRegion(
    'GB',
    '英国',
    '欧洲',
    r'英国|英國|伦敦|倫敦|北爱尔兰|(?<![a-z])united\s*kingdom|(?<![a-z])britain|(?<![a-z])england|(?<![a-z])scotland|(?<![a-z])wales|(?<![a-z])northern\s*ireland|(?<![a-z])london',
  ),
  ProxyRegion(
    'DE',
    '德国',
    '欧洲',
    r'德国|德國|法兰克福|法蘭克福|(?<![a-z])germany|(?<![a-z])frankfurt',
  ),
  ProxyRegion('FR', '法国', '欧洲', r'法国|法國|巴黎|(?<![a-z])france|(?<![a-z])paris'),
  ProxyRegion(
    'NL',
    '荷兰',
    '欧洲',
    r'荷兰|荷蘭|阿姆斯特丹|(?<![a-z])netherlands|(?<![a-z])holland|(?<![a-z])amsterdam',
  ),
  ProxyRegion(
    'CA',
    '加拿大',
    '美洲',
    r'加拿大|多伦多|多倫多|温哥华|溫哥華|(?<![a-z])canada|(?<![a-z])toronto|(?<![a-z])vancouver',
  ),
  ProxyRegion(
    'AU',
    '澳大利亚',
    '大洋洲',
    r'澳大利亚|澳大利亞|澳洲|悉尼|墨尔本|墨爾本|(?<![a-z])australia|(?<![a-z])sydney|(?<![a-z])melbourne',
  ),
  ProxyRegion(
    'RU',
    '俄罗斯',
    '欧洲',
    r'俄罗斯|俄羅斯|莫斯科|(?<![a-z])russia|(?<![a-z])moscow',
  ),
  ProxyRegion('IN', '印度', '亚洲', r'印度|孟买|孟買|(?<![a-z])india|(?<![a-z])mumbai'),
  ProxyRegion(
    'TH',
    '泰国',
    '亚洲',
    r'泰国|泰國|曼谷|(?<![a-z])thailand|(?<![a-z])bangkok',
  ),
  ProxyRegion(
    'VN',
    '越南',
    '亚洲',
    r'越南|胡志明|(?<![a-z])vietnam|(?<![a-z])viet\s*nam',
  ),
  ProxyRegion(
    'MY',
    '马来西亚',
    '亚洲',
    r'马来西亚|馬來西亞|大马|大馬|吉隆坡|(?<![a-z])malaysia|(?<![a-z])kuala\s*lumpur',
  ),
  ProxyRegion(
    'PH',
    '菲律宾',
    '亚洲',
    r'菲律宾|菲律賓|马尼拉|馬尼拉|(?<![a-z])philippines|(?<![a-z])manila',
  ),
  ProxyRegion(
    'ID',
    '印度尼西亚',
    '亚洲',
    r'印度尼西亚|印度尼西亞|印尼|雅加达|雅加達|(?<![a-z])indonesia|(?<![a-z])jakarta',
  ),
  ProxyRegion(
    'TR',
    '土耳其',
    '亚洲',
    r'土耳其|伊斯坦布尔|伊斯坦堡|(?<![a-z])turkey|(?<![a-z])turkiye|(?<![a-z])türkiye|(?<![a-z])istanbul',
  ),
  ProxyRegion(
    'BR',
    '巴西',
    '美洲',
    r'巴西|圣保罗|聖保羅|(?<![a-z])brazil|(?<![a-z])sao\s*paulo',
  ),
  ProxyRegion(
    'AR',
    '阿根廷',
    '美洲',
    r'阿根廷|布宜诺斯艾利斯|(?<![a-z])argentina|(?<![a-z])buenos\s*aires',
  ),
  ProxyRegion(
    'CH',
    '瑞士',
    '欧洲',
    r'瑞士|苏黎世|蘇黎世|(?<![a-z])switzerland|(?<![a-z])zurich',
  ),
  ProxyRegion(
    'SE',
    '瑞典',
    '欧洲',
    r'瑞典|斯德哥尔摩|斯德哥爾摩|(?<![a-z])sweden|(?<![a-z])stockholm',
  ),
  ProxyRegion(
    'ES',
    '西班牙',
    '欧洲',
    r'西班牙|马德里|馬德里|(?<![a-z])spain|(?<![a-z])madrid',
  ),
  ProxyRegion('IT', '意大利', '欧洲', r'意大利|米兰|米蘭|(?<![a-z])italy|(?<![a-z])milan'),
  ProxyRegion(
    'PL',
    '波兰',
    '欧洲',
    r'波兰|波蘭|华沙|華沙|(?<![a-z])poland|(?<![a-z])warsaw',
  ),
  ProxyRegion(
    'UA',
    '乌克兰',
    '欧洲',
    r'乌克兰|烏克蘭|基辅|基輔|(?<![a-z])ukraine|(?<![a-z])kyiv|(?<![a-z])kiev',
  ),
  ProxyRegion(
    'RO',
    '罗马尼亚',
    '欧洲',
    r'罗马尼亚|羅馬尼亞|布加勒斯特|(?<![a-z])romania|(?<![a-z])bucharest',
  ),
  ProxyRegion('CN', '中国', '亚洲', r'中国|中國|上海|北京|深圳|广州|廣州|(?<![a-z])china'),
  ProxyRegion(
    'AE',
    '阿联酋',
    '亚洲',
    r'阿联酋|阿拉伯联合酋长国|迪拜|(?<![a-z])dubai|united\s+arab\s+emirates',
  ),
  ProxyRegion('AF', '阿富汗', '亚洲', r'阿富汗|(?<![a-z])afghanistan'),
  ProxyRegion('AM', '亚美尼亚', '亚洲', r'亚美尼亚|(?<![a-z])armenia'),
  ProxyRegion('AZ', '阿塞拜疆', '亚洲', r'阿塞拜疆|(?<![a-z])azerbaijan'),
  ProxyRegion(
    'BD',
    '孟加拉国',
    '亚洲',
    r'孟加拉国|达卡|(?<![a-z])dhaka|(?<![a-z])bangladesh',
  ),
  ProxyRegion('BH', '巴林', '亚洲', r'巴林|(?<![a-z])bahrain'),
  ProxyRegion('BN', '文莱', '亚洲', r'文莱|(?<![a-z])brunei'),
  ProxyRegion('BT', '不丹', '亚洲', r'不丹|(?<![a-z])bhutan'),
  ProxyRegion('CC', '科科斯群岛', '亚洲', r'科科斯群岛|cocos\s+islands'),
  ProxyRegion('CX', '圣诞岛', '亚洲', r'圣诞岛|christmas\s+island'),
  ProxyRegion('CY', '塞浦路斯', '亚洲', r'塞浦路斯|(?<![a-z])cyprus'),
  ProxyRegion(
    'GE',
    '格鲁吉亚',
    '亚洲',
    r'格鲁吉亚|第比利斯|(?<![a-z])tbilisi|(?<![a-z])georgia',
  ),
  ProxyRegion('IL', '以色列', '亚洲', r'以色列|特拉维夫|tel\s*aviv|(?<![a-z])israel'),
  ProxyRegion(
    'IO',
    '英属印度洋领地',
    '亚洲',
    r'英属印度洋领地|british\s+indian\s+ocean\s+territory',
  ),
  ProxyRegion('IQ', '伊拉克', '亚洲', r'伊拉克|巴格达|(?<![a-z])baghdad|(?<![a-z])iraq'),
  ProxyRegion('IR', '伊朗', '亚洲', r'伊朗|德黑兰|(?<![a-z])tehran|(?<![a-z])iran'),
  ProxyRegion('JO', '约旦', '亚洲', r'约旦|安曼|(?<![a-z])amman|(?<![a-z])jordan'),
  ProxyRegion('KG', '吉尔吉斯斯坦', '亚洲', r'吉尔吉斯斯坦|(?<![a-z])kyrgyzstan'),
  ProxyRegion('KH', '柬埔寨', '亚洲', r'柬埔寨|金边|phnom\s*penh|(?<![a-z])cambodia'),
  ProxyRegion('KP', '朝鲜', '亚洲', r'朝鲜|平壤|(?<![a-z])pyongyang|朝鮮|north\s+korea'),
  ProxyRegion('KW', '科威特', '亚洲', r'科威特|(?<![a-z])kuwait'),
  ProxyRegion(
    'KZ',
    '哈萨克斯坦',
    '亚洲',
    r'哈萨克斯坦|阿拉木图|(?<![a-z])almaty|(?<![a-z])astana|(?<![a-z])kazakhstan',
  ),
  ProxyRegion('LA', '老挝', '亚洲', r'老挝|万象|(?<![a-z])vientiane|(?<![a-z])laos'),
  ProxyRegion('LB', '黎巴嫩', '亚洲', r'黎巴嫩|贝鲁特|(?<![a-z])beirut|(?<![a-z])lebanon'),
  ProxyRegion('LK', '斯里兰卡', '亚洲', r'斯里兰卡|科伦坡|(?<![a-z])colombo|sri\s+lanka'),
  ProxyRegion(
    'MM',
    '缅甸',
    '亚洲',
    r'缅甸|仰光|(?<![a-z])yangon|(?<![a-z])burma|(?<![a-z])myanmar',
  ),
  ProxyRegion(
    'MN',
    '蒙古',
    '亚洲',
    r'蒙古|乌兰巴托|(?<![a-z])ulaanbaatar|(?<![a-z])mongolia',
  ),
  ProxyRegion('MO', '澳门', '亚洲', r'澳门|澳門|(?<![a-z])macao|(?<![a-z])macau'),
  ProxyRegion('MV', '马尔代夫', '亚洲', r'马尔代夫|(?<![a-z])maldives'),
  ProxyRegion(
    'NP',
    '尼泊尔',
    '亚洲',
    r'尼泊尔|加德满都|(?<![a-z])kathmandu|(?<![a-z])nepal',
  ),
  ProxyRegion('OM', '阿曼', '亚洲', r'阿曼|马斯喀特|(?<![a-z])muscat|(?<![a-z])oman'),
  ProxyRegion(
    'PK',
    '巴基斯坦',
    '亚洲',
    r'巴基斯坦|卡拉奇|(?<![a-z])karachi|伊斯兰堡|(?<![a-z])islamabad|(?<![a-z])pakistan',
  ),
  ProxyRegion('PS', '巴勒斯坦', '亚洲', r'巴勒斯坦|(?<![a-z])palestine'),
  ProxyRegion('QA', '卡塔尔', '亚洲', r'卡塔尔|多哈|(?<![a-z])doha|(?<![a-z])qatar'),
  ProxyRegion(
    'SA',
    '沙特阿拉伯',
    '亚洲',
    r'沙特阿拉伯|沙特|利雅得|(?<![a-z])riyadh|saudi\s+arabia',
  ),
  ProxyRegion(
    'SY',
    '叙利亚',
    '亚洲',
    r'叙利亚|大马士革|(?<![a-z])damascus|(?<![a-z])syria',
  ),
  ProxyRegion('TJ', '塔吉克斯坦', '亚洲', r'塔吉克斯坦|(?<![a-z])tajikistan'),
  ProxyRegion('TL', '东帝汶', '亚洲', r'东帝汶|east\s*timor|(?<![a-z])timor[-\s]leste'),
  ProxyRegion('TM', '土库曼斯坦', '亚洲', r'土库曼斯坦|(?<![a-z])turkmenistan'),
  ProxyRegion(
    'UZ',
    '乌兹别克斯坦',
    '亚洲',
    r'乌兹别克斯坦|塔什干|(?<![a-z])tashkent|(?<![a-z])uzbekistan',
  ),
  ProxyRegion('YE', '也门', '亚洲', r'也门|(?<![a-z])yemen'),
  ProxyRegion(
    'AG',
    '安提瓜和巴布达',
    '美洲',
    r'安提瓜和巴布达|(?<![a-z])antigua|antigua\s+and\s+barbuda',
  ),
  ProxyRegion('AI', '安圭拉', '美洲', r'安圭拉|(?<![a-z])anguilla'),
  ProxyRegion('AW', '阿鲁巴', '美洲', r'阿鲁巴|(?<![a-z])aruba'),
  ProxyRegion('BB', '巴巴多斯', '美洲', r'巴巴多斯|(?<![a-z])barbados'),
  ProxyRegion('BL', '圣巴泰勒米', '美洲', r'圣巴泰勒米|saint\s+barthelemy'),
  ProxyRegion('BM', '百慕大', '美洲', r'百慕大|(?<![a-z])bermuda'),
  ProxyRegion('BO', '玻利维亚', '美洲', r'玻利维亚|(?<![a-z])bolivia'),
  ProxyRegion('BQ', '博奈尔', '美洲', r'博奈尔|(?<![a-z])bonaire'),
  ProxyRegion('BS', '巴哈马', '美洲', r'巴哈马|(?<![a-z])bahamas'),
  ProxyRegion('BZ', '伯利兹', '美洲', r'伯利兹|(?<![a-z])belize'),
  ProxyRegion('CL', '智利', '美洲', r'智利|圣地亚哥|(?<![a-z])santiago|(?<![a-z])chile'),
  ProxyRegion(
    'CO',
    '哥伦比亚',
    '美洲',
    r'哥伦比亚|波哥大|(?<![a-z])bogota|(?<![a-z])colombia',
  ),
  ProxyRegion('CR', '哥斯达黎加', '美洲', r'哥斯达黎加|costa\s+rica'),
  ProxyRegion('CU', '古巴', '美洲', r'古巴|哈瓦那|(?<![a-z])havana|(?<![a-z])cuba'),
  ProxyRegion('CW', '库拉索', '美洲', r'库拉索|(?<![a-z])curaçao|(?<![a-z])curacao'),
  ProxyRegion('DM', '多米尼克', '美洲', r'多米尼克|(?<![a-z])dominica'),
  ProxyRegion(
    'DO',
    '多米尼加',
    '美洲',
    r'多米尼加|(?<![a-z])dominican|圣多明各|santo\s*domingo|dominican\s+republic',
  ),
  ProxyRegion('EC', '厄瓜多尔', '美洲', r'厄瓜多尔|(?<![a-z])ecuador'),
  ProxyRegion(
    'FK',
    '福克兰群岛',
    '美洲',
    r'福克兰群岛|(?<![a-z])falkland|falkland\s+islands',
  ),
  ProxyRegion('GD', '格林纳达', '美洲', r'格林纳达|(?<![a-z])grenada'),
  ProxyRegion('GF', '法属圭亚那', '美洲', r'法属圭亚那|french\s+guiana'),
  ProxyRegion('GL', '格陵兰', '美洲', r'格陵兰|(?<![a-z])greenland'),
  ProxyRegion('GP', '瓜德罗普', '美洲', r'瓜德罗普|(?<![a-z])guadeloupe'),
  ProxyRegion('GS', '南乔治亚和南桑威奇群岛', '美洲', r'南乔治亚和南桑威奇群岛|south\s+georgia'),
  ProxyRegion('GT', '危地马拉', '美洲', r'危地马拉|(?<![a-z])guatemala'),
  ProxyRegion('GY', '圭亚那', '美洲', r'圭亚那|(?<![a-z])guyana'),
  ProxyRegion('HN', '洪都拉斯', '美洲', r'洪都拉斯|(?<![a-z])honduras'),
  ProxyRegion('HT', '海地', '美洲', r'海地|(?<![a-z])haiti'),
  ProxyRegion('JM', '牙买加', '美洲', r'牙买加|(?<![a-z])jamaica'),
  ProxyRegion('KN', '圣基茨和尼维斯', '美洲', r'圣基茨和尼维斯|saint\s+kitts\s+and\s+nevis'),
  ProxyRegion('KY', '开曼群岛', '美洲', r'开曼群岛|(?<![a-z])cayman|cayman\s+islands'),
  ProxyRegion('LC', '圣卢西亚', '美洲', r'圣卢西亚|saint\s+lucia'),
  ProxyRegion('MF', '圣马丁', '美洲', r'圣马丁|saint\s+martin'),
  ProxyRegion('MQ', '马提尼克', '美洲', r'马提尼克|(?<![a-z])martinique'),
  ProxyRegion('MS', '蒙特塞拉特', '美洲', r'蒙特塞拉特|(?<![a-z])montserrat'),
  ProxyRegion('MX', '墨西哥', '美洲', r'墨西哥|墨西哥城|mexico\s*city|(?<![a-z])mexico'),
  ProxyRegion('NI', '尼加拉瓜', '美洲', r'尼加拉瓜|(?<![a-z])nicaragua'),
  ProxyRegion('PA', '巴拿马', '美洲', r'巴拿马|(?<![a-z])panama'),
  ProxyRegion('PE', '秘鲁', '美洲', r'秘鲁|利马|(?<![a-z])lima|(?<![a-z])peru'),
  ProxyRegion(
    'PM',
    '圣皮埃尔和密克隆',
    '美洲',
    r'圣皮埃尔和密克隆|saint\s+pierre\s+and\s+miquelon',
  ),
  ProxyRegion('PR', '波多黎各', '美洲', r'波多黎各|puerto\s+rico'),
  ProxyRegion(
    'PY',
    '巴拉圭',
    '美洲',
    r'巴拉圭|亚松森|(?<![a-z])asuncion|(?<![a-z])paraguay',
  ),
  ProxyRegion('SR', '苏里南', '美洲', r'苏里南|(?<![a-z])suriname'),
  ProxyRegion('SV', '萨尔瓦多', '美洲', r'萨尔瓦多|el\s+salvador'),
  ProxyRegion('SX', '荷属圣马丁', '美洲', r'荷属圣马丁|sint\s+maarten'),
  ProxyRegion(
    'TC',
    '特克斯和凯科斯群岛',
    '美洲',
    r'特克斯和凯科斯群岛|turks\s*and\s*caicos|turks\s+and\s+caicos\s+islands',
  ),
  ProxyRegion(
    'TT',
    '特立尼达和多巴哥',
    '美洲',
    r'特立尼达和多巴哥|(?<![a-z])trinidad|trinidad\s+and\s+tobago',
  ),
  ProxyRegion(
    'UY',
    '乌拉圭',
    '美洲',
    r'乌拉圭|蒙得维的亚|(?<![a-z])montevideo|(?<![a-z])uruguay',
  ),
  ProxyRegion(
    'VC',
    '圣文森特和格林纳丁斯',
    '美洲',
    r'圣文森特和格林纳丁斯|saint\s*vincent|saint\s+vincent\s+and\s+the\s+grenadines',
  ),
  ProxyRegion(
    'VE',
    '委内瑞拉',
    '美洲',
    r'委内瑞拉|加拉加斯|(?<![a-z])caracas|(?<![a-z])venezuela',
  ),
  ProxyRegion('VG', '英属维尔京群岛', '美洲', r'英属维尔京群岛|british\s+virgin\s+islands'),
  ProxyRegion(
    'VI',
    '美属维尔京群岛',
    '美洲',
    r'美属维尔京群岛|us\s*virgin\s*islands|u\.s\.\s+virgin\s+islands',
  ),
  ProxyRegion('AD', '安道尔', '欧洲', r'安道尔|(?<![a-z])andorra'),
  ProxyRegion('AL', '阿尔巴尼亚', '欧洲', r'阿尔巴尼亚|(?<![a-z])albania'),
  ProxyRegion('AT', '奥地利', '欧洲', r'奥地利|维也纳|(?<![a-z])vienna|(?<![a-z])austria'),
  ProxyRegion('AX', '奥兰群岛', '欧洲', r'奥兰群岛|(?<![a-z])åland|aland\s+islands'),
  ProxyRegion(
    'BA',
    '波斯尼亚和黑塞哥维那',
    '欧洲',
    r'波斯尼亚和黑塞哥维那|波黑|(?<![a-z])bosnia|bosnia\s+and\s+herzegovina',
  ),
  ProxyRegion(
    'BE',
    '比利时',
    '欧洲',
    r'比利时|布鲁塞尔|(?<![a-z])brussels|(?<![a-z])belgium',
  ),
  ProxyRegion(
    'BG',
    '保加利亚',
    '欧洲',
    r'保加利亚|索非亚|(?<![a-z])sofia|(?<![a-z])bulgaria',
  ),
  ProxyRegion(
    'BY',
    '白俄罗斯',
    '欧洲',
    r'白俄罗斯|明斯克|(?<![a-z])minsk|(?<![a-z])belarus',
  ),
  ProxyRegion(
    'CZ',
    '捷克',
    '欧洲',
    r'捷克|布拉格|(?<![a-z])prague|czech\s*republic|(?<![a-z])czechia',
  ),
  ProxyRegion(
    'DK',
    '丹麦',
    '欧洲',
    r'丹麦|哥本哈根|(?<![a-z])copenhagen|(?<![a-z])denmark',
  ),
  ProxyRegion(
    'EE',
    '爱沙尼亚',
    '欧洲',
    r'爱沙尼亚|塔林|(?<![a-z])tallinn|(?<![a-z])estonia',
  ),
  ProxyRegion(
    'FI',
    '芬兰',
    '欧洲',
    r'芬兰|赫尔辛基|(?<![a-z])helsinki|(?<![a-z])finland',
  ),
  ProxyRegion('FO', '法罗群岛', '欧洲', r'法罗群岛|faroe\s+islands'),
  ProxyRegion('GG', '根西岛', '欧洲', r'根西岛|(?<![a-z])guernsey'),
  ProxyRegion('GI', '直布罗陀', '欧洲', r'直布罗陀|(?<![a-z])gibraltar'),
  ProxyRegion('GR', '希腊', '欧洲', r'希腊|雅典|(?<![a-z])athens|(?<![a-z])greece'),
  ProxyRegion(
    'HR',
    '克罗地亚',
    '欧洲',
    r'克罗地亚|萨格勒布|(?<![a-z])zagreb|(?<![a-z])croatia',
  ),
  ProxyRegion(
    'HU',
    '匈牙利',
    '欧洲',
    r'匈牙利|布达佩斯|(?<![a-z])budapest|(?<![a-z])hungary',
  ),
  ProxyRegion('IE', '爱尔兰', '欧洲', r'爱尔兰|都柏林|(?<![a-z])dublin|(?<![a-z])ireland'),
  ProxyRegion('IM', '马恩岛', '欧洲', r'马恩岛|isle\s+of\s+man'),
  ProxyRegion(
    'IS',
    '冰岛',
    '欧洲',
    r'冰岛|雷克雅未克|(?<![a-z])reykjavik|(?<![a-z])iceland',
  ),
  ProxyRegion('JE', '泽西岛', '欧洲', r'泽西岛|(?<![a-z])jersey'),
  ProxyRegion('LI', '列支敦士登', '欧洲', r'列支敦士登|(?<![a-z])liechtenstein'),
  ProxyRegion(
    'LT',
    '立陶宛',
    '欧洲',
    r'立陶宛|维尔纽斯|(?<![a-z])vilnius|(?<![a-z])lithuania',
  ),
  ProxyRegion('LU', '卢森堡', '欧洲', r'卢森堡|(?<![a-z])luxembourg'),
  ProxyRegion('LV', '拉脱维亚', '欧洲', r'拉脱维亚|里加|(?<![a-z])riga|(?<![a-z])latvia'),
  ProxyRegion('MC', '摩纳哥', '欧洲', r'摩纳哥|(?<![a-z])monaco'),
  ProxyRegion('MD', '摩尔多瓦', '欧洲', r'摩尔多瓦|(?<![a-z])moldova'),
  ProxyRegion('ME', '黑山', '欧洲', r'黑山|(?<![a-z])montenegro'),
  ProxyRegion(
    'MK',
    '北马其顿',
    '欧洲',
    r'北马其顿|马其顿|(?<![a-z])macedonia|(?<![a-z])skopje|north\s+macedonia',
  ),
  ProxyRegion('MT', '马耳他', '欧洲', r'马耳他|(?<![a-z])malta'),
  ProxyRegion('NO', '挪威', '欧洲', r'挪威|奥斯陆|(?<![a-z])oslo|(?<![a-z])norway'),
  ProxyRegion(
    'PT',
    '葡萄牙',
    '欧洲',
    r'葡萄牙|里斯本|(?<![a-z])lisbon|(?<![a-z])portugal',
  ),
  ProxyRegion(
    'RS',
    '塞尔维亚',
    '欧洲',
    r'塞尔维亚|贝尔格莱德|(?<![a-z])belgrade|(?<![a-z])serbia',
  ),
  ProxyRegion(
    'SI',
    '斯洛文尼亚',
    '欧洲',
    r'斯洛文尼亚|卢布尔雅那|(?<![a-z])ljubljana|(?<![a-z])slovenia',
  ),
  ProxyRegion(
    'SJ',
    '斯瓦尔巴和扬马延',
    '欧洲',
    r'斯瓦尔巴和扬马延|(?<![a-z])svalbard|svalbard\s+and\s+jan\s+mayen',
  ),
  ProxyRegion(
    'SK',
    '斯洛伐克',
    '欧洲',
    r'斯洛伐克|布拉迪斯拉发|(?<![a-z])bratislava|(?<![a-z])slovakia',
  ),
  ProxyRegion('SM', '圣马力诺', '欧洲', r'圣马力诺|san\s+marino'),
  ProxyRegion('VA', '梵蒂冈', '欧洲', r'梵蒂冈|(?<![a-z])vatican|vatican\s+city'),
  ProxyRegion('AQ', '南极洲', '大洋洲', r'南极洲|(?<![a-z])antarctica'),
  ProxyRegion('AS', '美属萨摩亚', '大洋洲', r'美属萨摩亚|american\s+samoa'),
  ProxyRegion('BV', '布韦岛', '大洋洲', r'布韦岛|bouvet\s+island'),
  ProxyRegion('CK', '库克群岛', '大洋洲', r'库克群岛|cook\s+islands'),
  ProxyRegion('FJ', '斐济', '大洋洲', r'斐济|(?<![a-z])fiji'),
  ProxyRegion('FM', '密克罗尼西亚', '大洋洲', r'密克罗尼西亚|(?<![a-z])micronesia'),
  ProxyRegion('GU', '关岛', '大洋洲', r'关岛|(?<![a-z])guam'),
  ProxyRegion(
    'HM',
    '赫德岛和麦克唐纳群岛',
    '大洋洲',
    r'赫德岛和麦克唐纳群岛|heard\s+island\s+and\s+mcdonald\s+islands',
  ),
  ProxyRegion('KI', '基里巴斯', '大洋洲', r'基里巴斯|(?<![a-z])kiribati'),
  ProxyRegion('MH', '马绍尔群岛', '大洋洲', r'马绍尔群岛|marshall\s+islands'),
  ProxyRegion(
    'MP',
    '北马里亚纳群岛',
    '大洋洲',
    r'北马里亚纳群岛|塞班|(?<![a-z])saipan|northern\s+mariana\s+islands',
  ),
  ProxyRegion('NC', '新喀里多尼亚', '大洋洲', r'新喀里多尼亚|new\s+caledonia'),
  ProxyRegion('NF', '诺福克岛', '大洋洲', r'诺福克岛|norfolk\s+island'),
  ProxyRegion('NR', '瑙鲁', '大洋洲', r'瑙鲁|(?<![a-z])nauru'),
  ProxyRegion('NU', '纽埃', '大洋洲', r'纽埃|(?<![a-z])niue'),
  ProxyRegion(
    'NZ',
    '新西兰',
    '大洋洲',
    r'新西兰|奥克兰|(?<![a-z])auckland|惠灵顿|(?<![a-z])wellington|new\s+zealand',
  ),
  ProxyRegion(
    'PF',
    '法属波利尼西亚',
    '大洋洲',
    r'法属波利尼西亚|大溪地|(?<![a-z])tahiti|french\s+polynesia',
  ),
  ProxyRegion('PG', '巴布亚新几内亚', '大洋洲', r'巴布亚新几内亚|papua\s+new\s+guinea'),
  ProxyRegion(
    'PN',
    '皮特凯恩群岛',
    '大洋洲',
    r'皮特凯恩群岛|(?<![a-z])pitcairn|pitcairn\s+islands',
  ),
  ProxyRegion('PW', '帕劳', '大洋洲', r'帕劳|(?<![a-z])palau'),
  ProxyRegion('SB', '所罗门群岛', '大洋洲', r'所罗门群岛|solomon\s+islands'),
  ProxyRegion(
    'TF',
    '法属南部和南极领地',
    '大洋洲',
    r'法属南部和南极领地|french\s+southern\s+territories',
  ),
  ProxyRegion('TK', '托克劳', '大洋洲', r'托克劳|(?<![a-z])tokelau'),
  ProxyRegion('TO', '汤加', '大洋洲', r'汤加|(?<![a-z])tonga'),
  ProxyRegion('TV', '图瓦卢', '大洋洲', r'图瓦卢|(?<![a-z])tuvalu'),
  ProxyRegion(
    'UM',
    '美国本土外小岛屿',
    '大洋洲',
    r'美国本土外小岛屿|u\.s\.\s+minor\s+outlying\s+islands',
  ),
  ProxyRegion('VU', '瓦努阿图', '大洋洲', r'瓦努阿图|(?<![a-z])vanuatu'),
  ProxyRegion('WF', '瓦利斯和富图纳', '大洋洲', r'瓦利斯和富图纳|wallis\s+and\s+futuna'),
  ProxyRegion('WS', '萨摩亚', '大洋洲', r'萨摩亚|(?<![a-z])samoa'),
  ProxyRegion('AO', '安哥拉', '非洲', r'安哥拉|(?<![a-z])angola'),
  ProxyRegion('BF', '布基纳法索', '非洲', r'布基纳法索|burkina\s+faso'),
  ProxyRegion('BI', '布隆迪', '非洲', r'布隆迪|(?<![a-z])burundi'),
  ProxyRegion('BJ', '贝宁', '非洲', r'贝宁|(?<![a-z])benin'),
  ProxyRegion('BW', '博茨瓦纳', '非洲', r'博茨瓦纳|(?<![a-z])botswana'),
  ProxyRegion(
    'CD',
    '刚果民主共和国',
    '非洲',
    r'刚果民主共和国|刚果（金）|刚果金|民主刚果|dr\s*congo|(?<![a-z])drc|democratic\s+republic\s+of\s+the\s+congo',
  ),
  ProxyRegion('CF', '中非共和国', '非洲', r'中非共和国|中非|central\s+african\s+republic'),
  ProxyRegion(
    'CG',
    '刚果共和国',
    '非洲',
    r'刚果共和国|刚果（布）|刚果|(?<![a-z])congo|republic\s+of\s+the\s+congo',
  ),
  ProxyRegion('CI', '科特迪瓦', '非洲', r'科特迪瓦|cote\s*d.ivoire|ivory\s+coast'),
  ProxyRegion('CM', '喀麦隆', '非洲', r'喀麦隆|(?<![a-z])cameroon'),
  ProxyRegion('CV', '佛得角', '非洲', r'佛得角|cape\s*verde|cabo\s+verde'),
  ProxyRegion('DJ', '吉布提', '非洲', r'吉布提|(?<![a-z])djibouti'),
  ProxyRegion(
    'DZ',
    '阿尔及利亚',
    '非洲',
    r'阿尔及利亚|阿尔及尔|(?<![a-z])algiers|(?<![a-z])algeria',
  ),
  ProxyRegion('EG', '埃及', '非洲', r'埃及|开罗|(?<![a-z])cairo|(?<![a-z])egypt'),
  ProxyRegion('EH', '西撒哈拉', '非洲', r'西撒哈拉|western\s+sahara'),
  ProxyRegion('ER', '厄立特里亚', '非洲', r'厄立特里亚|(?<![a-z])eritrea'),
  ProxyRegion(
    'ET',
    '埃塞俄比亚',
    '非洲',
    r'埃塞俄比亚|亚的斯亚贝巴|addis\s*ababa|(?<![a-z])ethiopia',
  ),
  ProxyRegion('GA', '加蓬', '非洲', r'加蓬|(?<![a-z])gabon'),
  ProxyRegion('GH', '加纳', '非洲', r'加纳|阿克拉|(?<![a-z])accra|(?<![a-z])ghana'),
  ProxyRegion('GM', '冈比亚', '非洲', r'冈比亚|(?<![a-z])gambia'),
  ProxyRegion('GN', '几内亚', '非洲', r'几内亚|(?<![a-z])guinea'),
  ProxyRegion('GQ', '赤道几内亚', '非洲', r'赤道几内亚|equatorial\s+guinea'),
  ProxyRegion('GW', '几内亚比绍', '非洲', r'几内亚比绍|(?<![a-z])guinea[-\s]bissau'),
  ProxyRegion('KE', '肯尼亚', '非洲', r'肯尼亚|内罗毕|(?<![a-z])nairobi|(?<![a-z])kenya'),
  ProxyRegion('KM', '科摩罗', '非洲', r'科摩罗|(?<![a-z])comoros'),
  ProxyRegion('LR', '利比里亚', '非洲', r'利比里亚|(?<![a-z])liberia'),
  ProxyRegion('LS', '莱索托', '非洲', r'莱索托|(?<![a-z])lesotho'),
  ProxyRegion('LY', '利比亚', '非洲', r'利比亚|的黎波里|(?<![a-z])tripoli|(?<![a-z])libya'),
  ProxyRegion(
    'MA',
    '摩洛哥',
    '非洲',
    r'摩洛哥|卡萨布兰卡|(?<![a-z])casablanca|(?<![a-z])morocco',
  ),
  ProxyRegion('MG', '马达加斯加', '非洲', r'马达加斯加|(?<![a-z])madagascar'),
  ProxyRegion('ML', '马里', '非洲', r'马里|(?<![a-z])mali'),
  ProxyRegion('MR', '毛里塔尼亚', '非洲', r'毛里塔尼亚|(?<![a-z])mauritania'),
  ProxyRegion('MU', '毛里求斯', '非洲', r'毛里求斯|(?<![a-z])mauritius'),
  ProxyRegion('MW', '马拉维', '非洲', r'马拉维|(?<![a-z])malawi'),
  ProxyRegion('MZ', '莫桑比克', '非洲', r'莫桑比克|(?<![a-z])mozambique'),
  ProxyRegion('NA', '纳米比亚', '非洲', r'纳米比亚|(?<![a-z])namibia'),
  ProxyRegion('NE', '尼日尔', '非洲', r'尼日尔|(?<![a-z])niger'),
  ProxyRegion(
    'NG',
    '尼日利亚',
    '非洲',
    r'尼日利亚|拉各斯|(?<![a-z])lagos|(?<![a-z])nigeria',
  ),
  ProxyRegion('RE', '留尼汪', '非洲', r'留尼汪|(?<![a-z])réunion|(?<![a-z])reunion'),
  ProxyRegion('RW', '卢旺达', '非洲', r'卢旺达|(?<![a-z])rwanda'),
  ProxyRegion('SC', '塞舌尔', '非洲', r'塞舌尔|(?<![a-z])seychelles'),
  ProxyRegion('SD', '苏丹', '非洲', r'苏丹|喀土穆|(?<![a-z])khartoum|(?<![a-z])sudan'),
  ProxyRegion('SH', '圣赫勒拿', '非洲', r'圣赫勒拿|saint\s+helena'),
  ProxyRegion('SL', '塞拉利昂', '非洲', r'塞拉利昂|sierra\s+leone'),
  ProxyRegion(
    'SN',
    '塞内加尔',
    '非洲',
    r'塞内加尔|达喀尔|(?<![a-z])dakar|(?<![a-z])senegal',
  ),
  ProxyRegion('SO', '索马里', '非洲', r'索马里|(?<![a-z])somalia'),
  ProxyRegion('SS', '南苏丹', '非洲', r'南苏丹|south\s+sudan'),
  ProxyRegion(
    'ST',
    '圣多美和普林西比',
    '非洲',
    r'圣多美和普林西比|sao\s*tome|sao\s+tome\s+and\s+principe',
  ),
  ProxyRegion(
    'SZ',
    '斯威士兰',
    '非洲',
    r'斯威士兰|(?<![a-z])swaziland|(?<![a-z])eswatini',
  ),
  ProxyRegion('TD', '乍得', '非洲', r'乍得|(?<![a-z])chad'),
  ProxyRegion('TG', '多哥', '非洲', r'多哥|(?<![a-z])togo'),
  ProxyRegion('TN', '突尼斯', '非洲', r'突尼斯|(?<![a-z])tunisia'),
  ProxyRegion('TZ', '坦桑尼亚', '非洲', r'坦桑尼亚|(?<![a-z])tanzania'),
  ProxyRegion('UG', '乌干达', '非洲', r'乌干达|(?<![a-z])uganda'),
  ProxyRegion('YT', '马约特', '非洲', r'马约特|(?<![a-z])mayotte'),
  ProxyRegion(
    'ZA',
    '南非',
    '非洲',
    r'南非|约翰内斯堡|(?<![a-z])johannesburg|开普敦|cape\s*town|south\s+africa',
  ),
  ProxyRegion('ZM', '赞比亚', '非洲', r'赞比亚|(?<![a-z])zambia'),
  ProxyRegion('ZW', '津巴布韦', '非洲', r'津巴布韦|(?<![a-z])zimbabwe'),
];

/// Picker order: common first, then continents in this order.
const proxyRegionContinents = ['亚洲', '美洲', '欧洲', '大洋洲', '非洲'];

/// The original thirty, shown first in the manual flag picker.
const commonProxyRegionCodes = [
  'HK',
  'TW',
  'JP',
  'SG',
  'US',
  'KR',
  'GB',
  'DE',
  'FR',
  'NL',
  'CA',
  'AU',
  'RU',
  'IN',
  'TH',
  'VN',
  'MY',
  'PH',
  'ID',
  'TR',
  'BR',
  'AR',
  'CH',
  'SE',
  'ES',
  'IT',
  'PL',
  'UA',
  'RO',
  'CN',
];

ProxyRegion? proxyRegionOf(String? code) {
  if (code == null) return null;
  for (final region in proxyRegions) {
    if (region.code == code) return region;
  }
  return null;
}

/// A regional-indicator pair anywhere in the name counts as flagged.
final _flagPattern = RegExp(r'[\u{1F1E6}-\u{1F1FF}]{2}', unicode: true);

bool hasFlagEmoji(String name) => _flagPattern.hasMatch(name);

/// Subscription bookkeeping entries, never real exits.
final _infoPattern = RegExp(
  r'剩余|剩餘|已用|流量\s*[:：]|到期|过期|過期|有效期|重置|官网|官網|网址|網址'
  r'|域名|公告|套餐|客服|群组|群組|频道|頻道|traffic|remaining|expir|reset'
  r'|website|telegram|(?<![a-z])tg(?![a-z])',
  caseSensitive: false,
);

bool isInfoProxyName(String name) => _infoPattern.hasMatch(name);

/// Region code read off the name itself, null when nothing matches.
/// Info entries and already-flagged names are the caller's concern.
/// The longest name match wins, so 赤道几内亚 beats 几内亚 and
/// 印度尼西亚 beats 印度; a bare two-letter code only counts when
/// no name matched, and lowercase codes that are English words
/// (in, it, us...) never count.
String? detectRegionCode(String name) {
  String? best;
  var bestLength = 0;
  for (final region in proxyRegions) {
    for (final match in region.regex.allMatches(name)) {
      final length = match.end - match.start;
      if (length > bestLength) {
        bestLength = length;
        best = region.code;
      }
    }
  }
  if (best != null) return best;
  for (final match in _codePattern.allMatches(name)) {
    final token = match.group(1)!;
    final code = token == 'UK' ? 'GB' : token.toUpperCase();
    if (proxyRegionOf(code) == null) continue;
    if (token != token.toUpperCase() && _englishWordCodes.contains(code)) {
      continue;
    }
    return code;
  }
  return null;
}

final _codePattern = RegExp(r'(?<![A-Za-z])([A-Za-z]{2})(?![A-Za-z])');

const _englishWordCodes = {
  'AM',
  'AN',
  'AS',
  'AT',
  'BE',
  'BY',
  'DO',
  'GO',
  'IN',
  'IS',
  'IT',
  'ME',
  'NO',
  'PA',
  'SO',
  'TO',
  'US',
};

/// Display name with its flag. The real name never changes: a manual
/// pick wins ([manualCode] '' means no flag at all), then the name's
/// own flag, then name detection, then the exit-IP result in
/// [autoCode]. Marks show the source: exit-IP star (confirmed by
/// lookup), name-detected question mark (guessed from the name), manual
/// pointing hand; a name-embedded flag carries no mark. Info
/// entries never get a flag.
String proxyDisplayName(
  String name, {
  String? manualCode,
  String? autoCode,
  bool autoEnabled = true,
}) {
  if (manualCode != null) {
    final flag = flagEmoji(manualCode);
    return flag.isEmpty ? name : '$flag👆 $name';
  }
  if (!autoEnabled) return name;
  if (hasFlagEmoji(name) || isInfoProxyName(name)) return name;
  final detected = detectRegionCode(name);
  final flag = flagEmoji(detected ?? autoCode);
  if (flag.isEmpty) return name;
  return detected == null ? '$flag★ $name' : '$flag? $name';
}

/// Whether the exit-IP fallback still owes this name an answer.
bool needsExitFlagLookup(
  String name, {
  String? manualCode,
  String? autoCode,
  bool autoEnabled = true,
}) {
  return autoEnabled &&
      manualCode == null &&
      autoCode == null &&
      !hasFlagEmoji(name) &&
      !isInfoProxyName(name) &&
      detectRegionCode(name) == null;
}

/// Sequential exit-IP flag lookups for one batch at a time. Names
/// queue deduplicated; a name that answered or failed is not asked
/// again this session unless [forget] clears it (manual restore).
/// [lookupBatch] receives the whole pending batch so the caller can
/// inject every listener in one config apply, then answer one by
/// one; it returns the codes it found, keyed by name.
class FlagLookupQueue {
  FlagLookupQueue({
    required this.needsLookup,
    required this.lookupBatch,
    required this.record,
  });

  final bool Function(String name) needsLookup;
  final Future<Map<String, String>> Function(List<String> names) lookupBatch;
  final Future<void> Function(String name, String code) record;

  final _pending = <String>[];
  final _attempted = <String>{};
  var _running = false;

  bool get isRunning => _running;
  List<String> get pending => List.unmodifiable(_pending);

  void forget(String name) => _attempted.remove(name);

  void enqueue(Iterable<String> names) {
    for (final name in names) {
      if (_attempted.contains(name) || _pending.contains(name)) continue;
      if (!needsLookup(name)) continue;
      _pending.add(name);
    }
    if (_pending.isNotEmpty) unawaited(_drain());
  }

  Future<void> _drain() async {
    if (_running) return;
    _running = true;
    try {
      while (_pending.isNotEmpty) {
        final batch = [
          for (final name in _pending)
            if (needsLookup(name)) name,
        ].take(30).toList();
        _pending.removeWhere(batch.contains);
        if (batch.isEmpty) break;
        _attempted.addAll(batch);
        Map<String, String> found;
        try {
          found = await lookupBatch(batch);
        } catch (_) {
          // Aborted (VPN off, profile switched, busy): not an
          // answer, so the batch goes back for a later retry.
          _attempted.removeAll(batch);
          _pending.insertAll(0, batch);
          break;
        }
        for (final entry in found.entries) {
          if (batch.contains(entry.key) && needsLookup(entry.key)) {
            await record(entry.key, entry.value);
          }
        }
      }
    } finally {
      _running = false;
    }
  }
}

/// Node list subtitle: delay, speed when tested, protocol. An
/// untested speed leaves no placeholder behind.
String proxyNodeSubtitle({
  required int delay,
  double? speed,
  String? type,
  String? extra,
}) {
  return [
    delay > 0
        ? '$delay ms'
        : delay < 0
        ? '超时'
        : '未测延迟',
    if (speed != null)
      speed > 0 ? '${speed.toStringAsFixed(1)}MB/s' : '测速失败',
    if (type != null && type.isNotEmpty) type,
    if (extra != null && extra.isNotEmpty) extra,
  ].join(' · ');
}
