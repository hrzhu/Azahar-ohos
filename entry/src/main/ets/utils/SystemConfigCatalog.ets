// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

/**
 * ArkTS-safe numeric mirrors for 3DS emulated region (`Settings::values.region_value`),
 * 3DS NAND system language (`Service::CFG::SystemLanguage`), and 3DS NAND country codes
 * (`Service::CFG::ConsoleCountryInfo.country_code`).
 */
export class EmulatedRegionValue {
  static readonly AUTO_SELECT: number = -1;
  static readonly JPN: number = 0;
  static readonly USA: number = 1;
  static readonly EUR: number = 2;
  static readonly AUS: number = 3;
  static readonly CHN: number = 4;
  static readonly KOR: number = 5;
  static readonly TWN: number = 6;
}

export const DEFAULT_SYSTEM_LANGUAGE_CODE: number = 1; // English (matches cfg_defaults.cpp)
export const DEFAULT_SYSTEM_COUNTRY_CODE: number = 49; // United States (matches cfg_defaults.cpp)

export interface SystemOptionItem {
  code: number;
  label: string;
  keywords: string;
}

export const SYSTEM_REGION_OPTIONS: SystemOptionItem[] = [
  { code: EmulatedRegionValue.AUTO_SELECT, label: '自动选择（默认）', keywords: 'auto select zidong' },
  { code: EmulatedRegionValue.JPN, label: '日本（JPN）', keywords: 'jpn japan riben' },
  { code: EmulatedRegionValue.USA, label: '美国（USA）', keywords: 'usa us america meiguo' },
  { code: EmulatedRegionValue.EUR, label: '欧洲（EUR）', keywords: 'eur europe ouzhou' },
  { code: EmulatedRegionValue.AUS, label: '澳大利亚（AUS）', keywords: 'aus australia aodaliya' },
  { code: EmulatedRegionValue.CHN, label: '中国大陆（CHN）', keywords: 'chn china zhongguo' },
  { code: EmulatedRegionValue.KOR, label: '韩国（KOR）', keywords: 'kor korea hanguo' },
  { code: EmulatedRegionValue.TWN, label: '中国台湾（TWN）', keywords: 'twn taiwan' },
];

export const SYSTEM_LANGUAGE_OPTIONS: SystemOptionItem[] = [
  { code: 0, label: '日语（日本語）', keywords: 'jp japanese riben' },
  { code: 1, label: '英语（English）', keywords: 'en english yingyu' },
  { code: 2, label: '法语（Français）', keywords: 'fr french fayu' },
  { code: 3, label: '德语（Deutsch）', keywords: 'de german deyu' },
  { code: 4, label: '意大利语（Italiano）', keywords: 'it italian yidali' },
  { code: 5, label: '西班牙语（Español）', keywords: 'es spanish xibanya' },
  { code: 6, label: '简体中文', keywords: 'zh cn simplified chinese jianti zhongwen' },
  { code: 7, label: '韩语（한국어）', keywords: 'ko korean hanyu chaoxianyu' },
  { code: 8, label: '荷兰语（Nederlands）', keywords: 'nl dutch helan' },
  { code: 9, label: '葡萄牙语（Português）', keywords: 'pt portuguese putaoya' },
  { code: 10, label: '俄语（Русский）', keywords: 'ru russian eyu' },
  { code: 11, label: '繁体中文（正體中文）', keywords: 'tw traditional chinese fanti zhongwen' },
];

/**
 * All 133 valid 3DS country codes matching upstream `cfg.cpp` (`country_codes[187]`) and Android
 * `arrays.xml` / `values-b+zh+CN/strings.xml`. Common 3DS regions are pinned first for fast access,
 * followed by all remaining valid codes in upstream ID order (no duplicates).
 */
export const SYSTEM_COUNTRY_OPTIONS: SystemOptionItem[] = [
  // Pinned common 3DS countries/regions
  { code: 160, label: '中国大陆', keywords: 'cn china zhongguo dalu 160' },
  { code: 144, label: '中国香港', keywords: 'hk hong kong xianggang 144' },
  { code: 145, label: '中国澳门', keywords: 'mo macau macao aomen 145' },
  { code: 128, label: '中国台湾', keywords: 'tw taiwan 128' },
  { code: 1, label: '日本', keywords: 'jp japan riben 1' },
  { code: 49, label: '美国', keywords: 'us usa united states meiguo 49' },
  { code: 110, label: '英国', keywords: 'gb uk united kingdom yingguo 110' },
  { code: 136, label: '韩国', keywords: 'kr south korea hanguo 136' },

  // Remaining Americas (8..52 excluding 49)
  { code: 8, label: '安圭拉', keywords: 'ai anguilla 8' },
  { code: 9, label: '安提瓜和巴布达', keywords: 'ag antigua and barbuda 9' },
  { code: 10, label: '阿根廷', keywords: 'ar argentina 10' },
  { code: 11, label: '阿鲁巴', keywords: 'aw aruba 11' },
  { code: 12, label: '巴哈马', keywords: 'bs bahamas 12' },
  { code: 13, label: '巴巴多斯', keywords: 'bb barbados 13' },
  { code: 14, label: '伯利兹', keywords: 'bz belize 14' },
  { code: 15, label: '玻利维亚', keywords: 'bo bolivia 15' },
  { code: 16, label: '巴西', keywords: 'br brazil baxi 16' },
  { code: 17, label: '英属维尔京群岛', keywords: 'vg british virgin islands 17' },
  { code: 18, label: '加拿大', keywords: 'ca canada jianada 18' },
  { code: 19, label: '开曼群岛', keywords: 'ky cayman islands 19' },
  { code: 20, label: '智利', keywords: 'cl chile 20' },
  { code: 21, label: '哥伦比亚', keywords: 'co colombia 21' },
  { code: 22, label: '哥斯达黎加', keywords: 'cr costa rica 22' },
  { code: 23, label: '多米尼克', keywords: 'dm dominica 23' },
  { code: 24, label: '多米尼加', keywords: 'do dominican republic 24' },
  { code: 25, label: '厄瓜多尔', keywords: 'ec ecuador 25' },
  { code: 26, label: '萨尔瓦多', keywords: 'sv el salvador 26' },
  { code: 27, label: '法属圭亚那', keywords: 'gf french guiana 27' },
  { code: 28, label: '格林纳达', keywords: 'gd grenada 28' },
  { code: 29, label: '瓜德罗普', keywords: 'gp guadeloupe 29' },
  { code: 30, label: '危地马拉', keywords: 'gt guatemala 30' },
  { code: 31, label: '圭亚那', keywords: 'gy guyana 31' },
  { code: 32, label: '海地', keywords: 'ht haiti 32' },
  { code: 33, label: '洪都拉斯', keywords: 'hn honduras 33' },
  { code: 34, label: '牙买加', keywords: 'jm jamaica 34' },
  { code: 35, label: '马提尼克', keywords: 'mq martinique 35' },
  { code: 36, label: '墨西哥', keywords: 'mx mexico moxige 36' },
  { code: 37, label: '蒙特塞拉特', keywords: 'ms montserrat 37' },
  { code: 38, label: '荷属安的列斯群岛', keywords: 'an netherlands antilles 38' },
  { code: 39, label: '尼加拉瓜', keywords: 'ni nicaragua 39' },
  { code: 40, label: '巴拿马', keywords: 'pa panama 40' },
  { code: 41, label: '巴拉圭', keywords: 'py paraguay 41' },
  { code: 42, label: '秘鲁', keywords: 'pe peru 42' },
  { code: 43, label: '圣基茨和尼维斯', keywords: 'kn saint kitts and nevis 43' },
  { code: 44, label: '圣卢西亚', keywords: 'lc saint lucia 44' },
  { code: 45, label: '圣文森特和格林纳丁斯', keywords: 'vc saint vincent and the grenadines 45' },
  { code: 46, label: '苏里南', keywords: 'sr suriname 46' },
  { code: 47, label: '特立尼达和多巴哥', keywords: 'tt trinidad and tobago 47' },
  { code: 48, label: '特克斯和凯科斯群岛', keywords: 'tc turks and caicos islands 48' },
  { code: 50, label: '乌拉圭', keywords: 'uy uruguay 50' },
  { code: 51, label: '美属维尔京群岛', keywords: 'vi us virgin islands 51' },
  { code: 52, label: '委内瑞拉', keywords: 've venezuela 52' },

  // Europe / Oceania / Africa (64..127 excluding 110)
  { code: 64, label: '阿尔巴尼亚', keywords: 'al albania 64' },
  { code: 65, label: '澳大利亚', keywords: 'au australia aodaliya 65' },
  { code: 66, label: '奥地利', keywords: 'at austria 66' },
  { code: 67, label: '比利时', keywords: 'be belgium 67' },
  { code: 68, label: '波斯尼亚和黑塞哥维那', keywords: 'ba bosnia and herzegovina 68' },
  { code: 69, label: '博茨瓦纳', keywords: 'bw botswana 69' },
  { code: 70, label: '保加利亚', keywords: 'bg bulgaria 70' },
  { code: 71, label: '克罗地亚', keywords: 'hr croatia 71' },
  { code: 72, label: '塞浦路斯', keywords: 'cy cyprus 72' },
  { code: 73, label: '捷克', keywords: 'cz czech republic 73' },
  { code: 74, label: '丹麦', keywords: 'dk denmark 74' },
  { code: 75, label: '爱沙尼亚', keywords: 'ee estonia 75' },
  { code: 76, label: '芬兰', keywords: 'fi finland 76' },
  { code: 77, label: '法国', keywords: 'fr france faguo 77' },
  { code: 78, label: '德国', keywords: 'de germany deguo 78' },
  { code: 79, label: '希腊', keywords: 'gr greece 79' },
  { code: 80, label: '匈牙利', keywords: 'hu hungary 80' },
  { code: 81, label: '冰岛', keywords: 'is iceland 81' },
  { code: 82, label: '爱尔兰', keywords: 'ie ireland 82' },
  { code: 83, label: '意大利', keywords: 'it italy yidali 83' },
  { code: 84, label: '拉脱维亚', keywords: 'lv latvia 84' },
  { code: 85, label: '莱索托', keywords: 'ls lesotho 85' },
  { code: 86, label: '列支敦士登', keywords: 'li liechtenstein 86' },
  { code: 87, label: '立陶宛', keywords: 'lt lithuania 87' },
  { code: 88, label: '卢森堡', keywords: 'lu luxembourg 88' },
  { code: 89, label: '马其顿', keywords: 'mk macedonia 89' },
  { code: 90, label: '马耳他', keywords: 'mt malta 90' },
  { code: 91, label: '黑山', keywords: 'me montenegro 91' },
  { code: 92, label: '莫桑比克', keywords: 'mz mozambique 92' },
  { code: 93, label: '纳米比亚', keywords: 'na namibia 93' },
  { code: 94, label: '荷兰', keywords: 'nl netherlands helan 94' },
  { code: 95, label: '新西兰', keywords: 'nz new zealand xinxilan 95' },
  { code: 96, label: '挪威', keywords: 'no norway 96' },
  { code: 97, label: '波兰', keywords: 'pl poland 97' },
  { code: 98, label: '葡萄牙', keywords: 'pt portugal putaoya 98' },
  { code: 99, label: '罗马尼亚', keywords: 'ro romania 99' },
  { code: 100, label: '俄罗斯', keywords: 'ru russia eluosi 100' },
  { code: 101, label: '塞尔维亚', keywords: 'rs serbia 101' },
  { code: 102, label: '斯洛伐克', keywords: 'sk slovakia 102' },
  { code: 103, label: '斯洛文尼亚', keywords: 'si slovenia 103' },
  { code: 104, label: '南非', keywords: 'za south africa 104' },
  { code: 105, label: '西班牙', keywords: 'es spain xibanya 105' },
  { code: 106, label: '斯威士兰', keywords: 'sz swaziland 106' },
  { code: 107, label: '瑞典', keywords: 'se sweden ruidian 107' },
  { code: 108, label: '瑞士', keywords: 'ch switzerland ruishi 108' },
  { code: 109, label: '土耳其', keywords: 'tr turkey 109' },
  { code: 111, label: '赞比亚', keywords: 'zm zambia 111' },
  { code: 112, label: '津巴布韦', keywords: 'zw zimbabwe 112' },
  { code: 113, label: '阿塞拜疆', keywords: 'az azerbaijan 113' },
  { code: 114, label: '毛里塔尼亚', keywords: 'mr mauritania 114' },
  { code: 115, label: '马里', keywords: 'ml mali 115' },
  { code: 116, label: '尼日尔', keywords: 'ne niger 116' },
  { code: 117, label: '乍得', keywords: 'td chad 117' },
  { code: 118, label: '苏丹', keywords: 'sd sudan 118' },
  { code: 119, label: '厄立特里亚', keywords: 'er eritrea 119' },
  { code: 120, label: '吉布提', keywords: 'dj djibouti 120' },
  { code: 121, label: '索马里', keywords: 'so somalia 121' },
  { code: 122, label: '安道尔', keywords: 'ad andorra 122' },
  { code: 123, label: '直布罗陀', keywords: 'gi gibraltar 123' },
  { code: 124, label: '根西岛', keywords: 'gg guernsey 124' },
  { code: 125, label: '马恩岛', keywords: 'im isle of man 125' },
  { code: 126, label: '泽西岛', keywords: 'je jersey 126' },
  { code: 127, label: '摩纳哥', keywords: 'mc monaco 127' },

  // Southeast Asia (152..156)
  { code: 152, label: '印度尼西亚', keywords: 'id indonesia yinni 152' },
  { code: 153, label: '新加坡', keywords: 'sg singapore xinjiapo 153' },
  { code: 154, label: '泰国', keywords: 'th thailand taiguo 154' },
  { code: 155, label: '菲律宾', keywords: 'ph philippines feilvbin 155' },
  { code: 156, label: '马来西亚', keywords: 'my malaysia malaixiya 156' },

  // Middle East & South Asia (168..177)
  { code: 168, label: '阿联酋', keywords: 'ae uae united arab emirates 168' },
  { code: 169, label: '印度', keywords: 'in india yindu 169' },
  { code: 170, label: '埃及', keywords: 'eg egypt 170' },
  { code: 171, label: '阿曼', keywords: 'om oman 171' },
  { code: 172, label: '卡塔尔', keywords: 'qa qatar 172' },
  { code: 173, label: '科威特', keywords: 'kw kuwait 173' },
  { code: 174, label: '沙特阿拉伯', keywords: 'sa saudi arabia 174' },
  { code: 175, label: '叙利亚', keywords: 'sy syria 175' },
  { code: 176, label: '巴林', keywords: 'bh bahrain 176' },
  { code: 177, label: '约旦', keywords: 'jo jordan 177' },

  // European Microstates & Bermuda (184..186)
  { code: 184, label: '圣马力诺', keywords: 'sm san marino 184' },
  { code: 185, label: '梵蒂冈城', keywords: 'va vatican city 185' },
  { code: 186, label: '百慕大群岛', keywords: 'bm bermuda 186' },
];

export function sanitizeRegionValue(value: number): number {
  if (Number.isInteger(value) && value >= EmulatedRegionValue.JPN && value <= EmulatedRegionValue.TWN) {
    return value;
  }
  return EmulatedRegionValue.AUTO_SELECT;
}

export function getSystemRegionLabel(code: number): string {
  for (let i: number = 0; i < SYSTEM_REGION_OPTIONS.length; i++) {
    if (SYSTEM_REGION_OPTIONS[i].code === code) {
      return SYSTEM_REGION_OPTIONS[i].label;
    }
  }
  return '自动选择（默认）';
}

export function getSystemLanguageLabel(code: number): string {
  for (let i: number = 0; i < SYSTEM_LANGUAGE_OPTIONS.length; i++) {
    if (SYSTEM_LANGUAGE_OPTIONS[i].code === code) {
      return SYSTEM_LANGUAGE_OPTIONS[i].label;
    }
  }
  return `未知语言 (#${code})`;
}

export function getSystemCountryLabel(code: number): string {
  for (let i: number = 0; i < SYSTEM_COUNTRY_OPTIONS.length; i++) {
    if (SYSTEM_COUNTRY_OPTIONS[i].code === code) {
      return SYSTEM_COUNTRY_OPTIONS[i].label;
    }
  }
  return `未知国家/地区 (#${code})`;
}

export function filterSystemCountries(query: string): SystemOptionItem[] {
  const trimmed: string = query.trim().toLowerCase();
  if (trimmed.length === 0) {
    return SYSTEM_COUNTRY_OPTIONS;
  }
  const out: SystemOptionItem[] = [];
  for (let i: number = 0; i < SYSTEM_COUNTRY_OPTIONS.length; i++) {
    const item: SystemOptionItem = SYSTEM_COUNTRY_OPTIONS[i];
    if (item.label.toLowerCase().indexOf(trimmed) >= 0 ||
      item.keywords.indexOf(trimmed) >= 0) {
      out.push(item);
    }
  }
  return out;
}
