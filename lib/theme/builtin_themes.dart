/// 内置固定配色主题数据（不含节日主题，零额外 asset 依赖，五端通用）。
const List<Map<String, dynamic>> kBuiltinThemeJsonList = [
  {
    'id': 'bean-green',
    'name': {
      'zh': '豆沙绿',
      'zh_HK': '豆沙綠',
      'zh_TW': '豆沙綠',
      'en': 'Bean Green',
    },
    'kind': 'fixed',
    'group': 'reading',
    'order': 210,
    'style': {
      'surfaces': 'outlined',
      'controls': 'ink',
      'navIndicator': 'bar',
      'inputs': 'underline',
      'shadows': false,
      'quote': 'bar',
      'dataColors': 'muted',
    },
    'supportsPureBlack': false,
    'allowCustomAccent': true,
    'light': {
      'bg': '#C7EDCC',
      'fg': '#1F2A21',
      'fgMuted': '#4A5D4D',
      'border': '#A9D3AF',
      'hues': {
        'red': '#A23B33',
        'orange': '#A85F25',
        'yellow': '#8C7A1E',
        'green': '#2E7D5B',
        'cyan': '#2A7A7A',
        'blue': '#2F5F7A',
        'purple': '#6A4C86',
      },
    },
    'dark': {
      'bg': '#1B2620',
      'fg': '#D7E8DA',
      'fgMuted': '#9DB5A2',
      'border': '#2F4036',
      'hues': {
        'red': '#E39A90',
        'orange': '#E2AE7E',
        'yellow': '#D6C77C',
        'green': '#8FD1A8',
        'cyan': '#86CFC9',
        'blue': '#93BEDD',
        'purple': '#BFA6DA',
      },
    },
    'accents': [
      {
        'id': 'pine',
        'name': {
          'zh': '松绿',
          'en': 'Pine',
        },
        'light': '#2E7D5B',
        'dark': '#7FC9A3',
      },
      {
        'id': 'indigo',
        'name': {
          'zh': '黛蓝',
          'en': 'Indigo',
        },
        'light': '#2F5F7A',
        'dark': '#8DB8D6',
      },
      {
        'id': 'ochre',
        'name': {
          'zh': '赭石',
          'en': 'Ochre',
        },
        'light': '#8A5A2B',
        'dark': '#D9B07F',
      },
      {
        'id': 'plum',
        'name': {
          'zh': '梅紫',
          'en': 'Plum',
        },
        'light': '#6A4C86',
        'dark': '#BFA6DA',
      },
    ],
  },
  {
    'id': 'catppuccin-frappe',
    'name': {
      'zh': 'Catppuccin',
      'en': 'Catppuccin',
    },
    'kind': 'fixed',
    'group': 'code',
    'family': 'catppuccin',
    'variantName': {
      'en': 'Frappé',
    },
    'order': 100,
    'style': {
      'dataColors': 'harmonized',
    },
    'supportsPureBlack': true,
    'allowCustomAccent': true,
    'light': {
      'bg': '#EFF1F5',
      'fg': '#4C4F69',
      'fgMuted': '#6C6F85',
      'border': '#CCD0DA',
      'error': '#D20F39',
      'hues': {
        'red': '#D20F39',
        'orange': '#FE640B',
        'yellow': '#DF8E1D',
        'green': '#40A02B',
        'cyan': '#04A5E5',
        'blue': '#1E66F5',
        'purple': '#8839EF',
        'pink': '#EA76CB',
        'teal': '#179299',
      },
    },
    'dark': {
      'bg': '#303446',
      'fg': '#C6D0F5',
      'fgMuted': '#A5ADCE',
      'border': '#414559',
      'error': '#E78284',
      'hues': {
        'red': '#E78284',
        'orange': '#EF9F76',
        'yellow': '#E5C890',
        'green': '#A6D189',
        'cyan': '#99D1DB',
        'blue': '#8CAAEE',
        'purple': '#CA9EE6',
        'pink': '#F4B8E4',
        'teal': '#81C8BE',
      },
    },
    'accents': [
      {
        'id': 'mauve',
        'name': {
          'en': 'Mauve',
        },
        'light': '#8839EF',
        'dark': '#CA9EE6',
      },
      {
        'id': 'blue',
        'name': {
          'en': 'Blue',
        },
        'light': '#1E66F5',
        'dark': '#8CAAEE',
      },
      {
        'id': 'lavender',
        'name': {
          'en': 'Lavender',
        },
        'light': '#7287FD',
        'dark': '#BABBF1',
      },
      {
        'id': 'sapphire',
        'name': {
          'en': 'Sapphire',
        },
        'light': '#209FB5',
        'dark': '#85C1DC',
      },
      {
        'id': 'sky',
        'name': {
          'en': 'Sky',
        },
        'light': '#04A5E5',
        'dark': '#99D1DB',
      },
      {
        'id': 'teal',
        'name': {
          'en': 'Teal',
        },
        'light': '#179299',
        'dark': '#81C8BE',
      },
      {
        'id': 'green',
        'name': {
          'en': 'Green',
        },
        'light': '#40A02B',
        'dark': '#A6D189',
      },
      {
        'id': 'yellow',
        'name': {
          'en': 'Yellow',
        },
        'light': '#DF8E1D',
        'dark': '#E5C890',
      },
      {
        'id': 'peach',
        'name': {
          'en': 'Peach',
        },
        'light': '#FE640B',
        'dark': '#EF9F76',
      },
      {
        'id': 'maroon',
        'name': {
          'en': 'Maroon',
        },
        'light': '#E64553',
        'dark': '#EA999C',
      },
      {
        'id': 'red',
        'name': {
          'en': 'Red',
        },
        'light': '#D20F39',
        'dark': '#E78284',
      },
      {
        'id': 'pink',
        'name': {
          'en': 'Pink',
        },
        'light': '#EA76CB',
        'dark': '#F4B8E4',
      },
      {
        'id': 'flamingo',
        'name': {
          'en': 'Flamingo',
        },
        'light': '#DD7878',
        'dark': '#EEBEBE',
      },
      {
        'id': 'rosewater',
        'name': {
          'en': 'Rosewater',
        },
        'light': '#DC8A78',
        'dark': '#F2D5CF',
      },
    ],
  },
  {
    'id': 'catppuccin-macchiato',
    'name': {
      'zh': 'Catppuccin',
      'en': 'Catppuccin',
    },
    'kind': 'fixed',
    'group': 'code',
    'family': 'catppuccin',
    'variantName': {
      'en': 'Macchiato',
    },
    'order': 101,
    'style': {
      'dataColors': 'harmonized',
    },
    'supportsPureBlack': true,
    'allowCustomAccent': true,
    'light': {
      'bg': '#EFF1F5',
      'fg': '#4C4F69',
      'fgMuted': '#6C6F85',
      'border': '#CCD0DA',
      'error': '#D20F39',
      'hues': {
        'red': '#D20F39',
        'orange': '#FE640B',
        'yellow': '#DF8E1D',
        'green': '#40A02B',
        'cyan': '#04A5E5',
        'blue': '#1E66F5',
        'purple': '#8839EF',
        'pink': '#EA76CB',
        'teal': '#179299',
      },
    },
    'dark': {
      'bg': '#24273A',
      'fg': '#CAD3F5',
      'fgMuted': '#A5ADCB',
      'border': '#363A4F',
      'error': '#ED8796',
      'hues': {
        'red': '#ED8796',
        'orange': '#F5A97F',
        'yellow': '#EED49F',
        'green': '#A6DA95',
        'cyan': '#91D7E3',
        'blue': '#8AADF4',
        'purple': '#C6A0F6',
        'pink': '#F5BDE6',
        'teal': '#8BD5CA',
      },
    },
    'accents': [
      {
        'id': 'mauve',
        'name': {
          'en': 'Mauve',
        },
        'light': '#8839EF',
        'dark': '#C6A0F6',
      },
      {
        'id': 'blue',
        'name': {
          'en': 'Blue',
        },
        'light': '#1E66F5',
        'dark': '#8AADF4',
      },
      {
        'id': 'lavender',
        'name': {
          'en': 'Lavender',
        },
        'light': '#7287FD',
        'dark': '#B7BDF8',
      },
      {
        'id': 'sapphire',
        'name': {
          'en': 'Sapphire',
        },
        'light': '#209FB5',
        'dark': '#7DC4E4',
      },
      {
        'id': 'sky',
        'name': {
          'en': 'Sky',
        },
        'light': '#04A5E5',
        'dark': '#91D7E3',
      },
      {
        'id': 'teal',
        'name': {
          'en': 'Teal',
        },
        'light': '#179299',
        'dark': '#8BD5CA',
      },
      {
        'id': 'green',
        'name': {
          'en': 'Green',
        },
        'light': '#40A02B',
        'dark': '#A6DA95',
      },
      {
        'id': 'yellow',
        'name': {
          'en': 'Yellow',
        },
        'light': '#DF8E1D',
        'dark': '#EED49F',
      },
      {
        'id': 'peach',
        'name': {
          'en': 'Peach',
        },
        'light': '#FE640B',
        'dark': '#F5A97F',
      },
      {
        'id': 'maroon',
        'name': {
          'en': 'Maroon',
        },
        'light': '#E64553',
        'dark': '#EE99A0',
      },
      {
        'id': 'red',
        'name': {
          'en': 'Red',
        },
        'light': '#D20F39',
        'dark': '#ED8796',
      },
      {
        'id': 'pink',
        'name': {
          'en': 'Pink',
        },
        'light': '#EA76CB',
        'dark': '#F5BDE6',
      },
      {
        'id': 'flamingo',
        'name': {
          'en': 'Flamingo',
        },
        'light': '#DD7878',
        'dark': '#F0C6C6',
      },
      {
        'id': 'rosewater',
        'name': {
          'en': 'Rosewater',
        },
        'light': '#DC8A78',
        'dark': '#F4DBD6',
      },
    ],
  },
  {
    'id': 'catppuccin-mocha',
    'name': {
      'zh': 'Catppuccin',
      'en': 'Catppuccin',
    },
    'kind': 'fixed',
    'group': 'code',
    'family': 'catppuccin',
    'variantName': {
      'en': 'Mocha',
    },
    'order': 102,
    'style': {
      'dataColors': 'harmonized',
    },
    'supportsPureBlack': true,
    'allowCustomAccent': true,
    'light': {
      'bg': '#EFF1F5',
      'fg': '#4C4F69',
      'fgMuted': '#6C6F85',
      'border': '#CCD0DA',
      'error': '#D20F39',
      'hues': {
        'red': '#D20F39',
        'orange': '#FE640B',
        'yellow': '#DF8E1D',
        'green': '#40A02B',
        'cyan': '#04A5E5',
        'blue': '#1E66F5',
        'purple': '#8839EF',
        'pink': '#EA76CB',
        'teal': '#179299',
      },
    },
    'dark': {
      'bg': '#1E1E2E',
      'fg': '#CDD6F4',
      'fgMuted': '#A6ADC8',
      'border': '#313244',
      'error': '#F38BA8',
      'hues': {
        'red': '#F38BA8',
        'orange': '#FAB387',
        'yellow': '#F9E2AF',
        'green': '#A6E3A1',
        'cyan': '#89DCEB',
        'blue': '#89B4FA',
        'purple': '#CBA6F7',
        'pink': '#F5C2E7',
        'teal': '#94E2D5',
      },
    },
    'accents': [
      {
        'id': 'mauve',
        'name': {
          'en': 'Mauve',
        },
        'light': '#8839EF',
        'dark': '#CBA6F7',
      },
      {
        'id': 'blue',
        'name': {
          'en': 'Blue',
        },
        'light': '#1E66F5',
        'dark': '#89B4FA',
      },
      {
        'id': 'lavender',
        'name': {
          'en': 'Lavender',
        },
        'light': '#7287FD',
        'dark': '#B4BEFE',
      },
      {
        'id': 'sapphire',
        'name': {
          'en': 'Sapphire',
        },
        'light': '#209FB5',
        'dark': '#74C7EC',
      },
      {
        'id': 'sky',
        'name': {
          'en': 'Sky',
        },
        'light': '#04A5E5',
        'dark': '#89DCEB',
      },
      {
        'id': 'teal',
        'name': {
          'en': 'Teal',
        },
        'light': '#179299',
        'dark': '#94E2D5',
      },
      {
        'id': 'green',
        'name': {
          'en': 'Green',
        },
        'light': '#40A02B',
        'dark': '#A6E3A1',
      },
      {
        'id': 'yellow',
        'name': {
          'en': 'Yellow',
        },
        'light': '#DF8E1D',
        'dark': '#F9E2AF',
      },
      {
        'id': 'peach',
        'name': {
          'en': 'Peach',
        },
        'light': '#FE640B',
        'dark': '#FAB387',
      },
      {
        'id': 'maroon',
        'name': {
          'en': 'Maroon',
        },
        'light': '#E64553',
        'dark': '#EBA0AC',
      },
      {
        'id': 'red',
        'name': {
          'en': 'Red',
        },
        'light': '#D20F39',
        'dark': '#F38BA8',
      },
      {
        'id': 'pink',
        'name': {
          'en': 'Pink',
        },
        'light': '#EA76CB',
        'dark': '#F5C2E7',
      },
      {
        'id': 'flamingo',
        'name': {
          'en': 'Flamingo',
        },
        'light': '#DD7878',
        'dark': '#F2CDCD',
      },
      {
        'id': 'rosewater',
        'name': {
          'en': 'Rosewater',
        },
        'light': '#DC8A78',
        'dark': '#F5E0DC',
      },
    ],
  },
  {
    'id': 'cloud',
    'name': {
      'zh': '轻云',
      'en': 'Cloud',
    },
    'kind': 'fixed',
    'group': 'clean',
    'order': 50,
    'style': {
      'surfaces': 'raised',
      'inputs': 'outlined',
    },
    'supportsPureBlack': true,
    'allowCustomAccent': true,
    'light': {
      'bg': '#F2F3F5',
      'fg': '#1A1C1F',
      'fgMuted': '#5E636E',
      'border': '#E2E4E9',
      'roles': {
        'surfaceContainerLowest': '#FFFFFF',
      },
      'hues': {
        'red': '#D9453C',
        'orange': '#D9772B',
        'yellow': '#B88A00',
        'green': '#2E9A5B',
        'cyan': '#1593A8',
        'blue': '#2F6FED',
        'purple': '#7A5AF0',
        'teal': '#0F9488',
      },
    },
    'dark': {
      'bg': '#0F1113',
      'fg': '#ECEEF1',
      'fgMuted': '#A1A6B0',
      'border': '#282B30',
      'hues': {
        'red': '#F2776E',
        'orange': '#F0A060',
        'yellow': '#E6C55A',
        'green': '#5FCB8B',
        'cyan': '#55C7DB',
        'blue': '#6EA0FF',
        'purple': '#A592FF',
        'teal': '#4FCDBE',
      },
    },
    'accents': [
      {
        'id': 'indigo',
        'name': {
          'zh': '靛蓝',
          'en': 'Indigo',
        },
        'light': '#4F5FE0',
        'dark': '#8F9BFF',
      },
      {
        'id': 'blue',
        'name': {
          'zh': '晴蓝',
          'en': 'Blue',
        },
        'light': '#2F6FED',
        'dark': '#6EA0FF',
      },
      {
        'id': 'violet',
        'name': {
          'zh': '堇紫',
          'en': 'Violet',
        },
        'light': '#7A5AF0',
        'dark': '#A592FF',
      },
      {
        'id': 'teal',
        'name': {
          'zh': '青碧',
          'en': 'Teal',
        },
        'light': '#0F9488',
        'dark': '#4FCDBE',
      },
      {
        'id': 'rose',
        'name': {
          'zh': '蔷薇',
          'en': 'Rose',
        },
        'light': '#D6406E',
        'dark': '#FF86A8',
      },
      {
        'id': 'amber',
        'name': {
          'zh': '琥珀',
          'en': 'Amber',
        },
        'light': '#C27A12',
        'dark': '#F0B35E',
      },
    ],
  },
  {
    'id': 'dracula',
    'name': {
      'zh': 'Dracula',
      'en': 'Dracula',
    },
    'kind': 'fixed',
    'group': 'code',
    'order': 150,
    'style': {
      'dataColors': 'harmonized',
    },
    'supportsPureBlack': true,
    'allowCustomAccent': true,
    'light': {
      'bg': '#FFFBEB',
      'fg': '#1F1F1F',
      'fgMuted': '#6C664B',
      'border': '#CFCFDE',
      'error': '#CB3A2A',
      'hues': {
        'red': '#CB3A2A',
        'orange': '#A34D14',
        'yellow': '#846E15',
        'green': '#14710A',
        'cyan': '#036A96',
        'blue': '#3A5FCD',
        'purple': '#644AC9',
        'pink': '#A3144D',
      },
    },
    'dark': {
      'bg': '#282A36',
      'fg': '#F8F8F2',
      'fgMuted': '#B6B9CE',
      'border': '#44475A',
      'error': '#FF5555',
      'hues': {
        'red': '#FF5555',
        'orange': '#FFB86C',
        'yellow': '#F1FA8C',
        'green': '#50FA7B',
        'cyan': '#8BE9FD',
        'blue': '#6272A4',
        'purple': '#BD93F9',
        'pink': '#FF79C6',
      },
    },
    'accents': [
      {
        'id': 'purple',
        'name': {
          'zh': '紫',
          'en': 'Purple',
        },
        'light': '#644AC9',
        'dark': '#BD93F9',
      },
      {
        'id': 'pink',
        'name': {
          'zh': '粉',
          'en': 'Pink',
        },
        'light': '#A3144D',
        'dark': '#FF79C6',
      },
      {
        'id': 'cyan',
        'name': {
          'zh': '青',
          'en': 'Cyan',
        },
        'light': '#036A96',
        'dark': '#8BE9FD',
      },
      {
        'id': 'green',
        'name': {
          'zh': '绿',
          'en': 'Green',
        },
        'light': '#14710A',
        'dark': '#50FA7B',
      },
      {
        'id': 'orange',
        'name': {
          'zh': '橙',
          'en': 'Orange',
        },
        'light': '#A34D14',
        'dark': '#FFB86C',
      },
      {
        'id': 'red',
        'name': {
          'zh': '红',
          'en': 'Red',
        },
        'light': '#CB3A2A',
        'dark': '#FF5555',
      },
    ],
  },
  {
    'id': 'gruvbox',
    'name': {
      'zh': 'Gruvbox',
      'en': 'Gruvbox',
    },
    'kind': 'fixed',
    'group': 'code',
    'order': 120,
    'style': {
      'dataColors': 'harmonized',
    },
    'supportsPureBlack': true,
    'allowCustomAccent': true,
    'light': {
      'bg': '#FBF1C7',
      'fg': '#3C3836',
      'fgMuted': '#7C6F64',
      'border': '#D5C4A1',
      'error': '#9D0006',
      'hues': {
        'red': '#9D0006',
        'orange': '#AF3A03',
        'yellow': '#B57614',
        'green': '#79740E',
        'cyan': '#427B58',
        'blue': '#076678',
        'purple': '#8F3F71',
        'teal': '#427B58',
      },
    },
    'dark': {
      'bg': '#282828',
      'fg': '#EBDBB2',
      'fgMuted': '#A89984',
      'border': '#3C3836',
      'error': '#FB4934',
      'hues': {
        'red': '#FB4934',
        'orange': '#FE8019',
        'yellow': '#FABD2F',
        'green': '#B8BB26',
        'cyan': '#8EC07C',
        'blue': '#83A598',
        'purple': '#D3869B',
        'teal': '#8EC07C',
      },
    },
    'accents': [
      {
        'id': 'orange',
        'name': {
          'zh': '橙',
          'en': 'Orange',
        },
        'light': '#AF3A03',
        'dark': '#FE8019',
      },
      {
        'id': 'yellow',
        'name': {
          'zh': '黄',
          'en': 'Yellow',
        },
        'light': '#B57614',
        'dark': '#FABD2F',
      },
      {
        'id': 'green',
        'name': {
          'zh': '绿',
          'en': 'Green',
        },
        'light': '#79740E',
        'dark': '#B8BB26',
      },
      {
        'id': 'aqua',
        'name': {
          'zh': '水绿',
          'en': 'Aqua',
        },
        'light': '#427B58',
        'dark': '#8EC07C',
      },
      {
        'id': 'blue',
        'name': {
          'zh': '蓝',
          'en': 'Blue',
        },
        'light': '#076678',
        'dark': '#83A598',
      },
      {
        'id': 'purple',
        'name': {
          'zh': '紫',
          'en': 'Purple',
        },
        'light': '#8F3F71',
        'dark': '#D3869B',
      },
      {
        'id': 'red',
        'name': {
          'zh': '红',
          'en': 'Red',
        },
        'light': '#9D0006',
        'dark': '#FB4934',
      },
    ],
  },
  {
    'id': 'nord',
    'name': {
      'zh': 'Nord',
      'en': 'Nord',
    },
    'kind': 'fixed',
    'group': 'code',
    'order': 110,
    'style': {
      'dataColors': 'harmonized',
    },
    'supportsPureBlack': false,
    'allowCustomAccent': true,
    'light': {
      'bg': '#ECEFF4',
      'fg': '#2E3440',
      'fgMuted': '#4C566A',
      'border': '#D8DEE9',
      'hues': {
        'red': '#BF616A',
        'orange': '#D08770',
        'yellow': '#C29A3E',
        'green': '#7E9B5E',
        'cyan': '#5E9BB0',
        'blue': '#5E81AC',
        'purple': '#9A6E94',
        'teal': '#5F9A99',
      },
    },
    'dark': {
      'bg': '#2E3440',
      'fg': '#ECEFF4',
      'fgMuted': '#C1C7D3',
      'border': '#434C5E',
      'hues': {
        'red': '#BF616A',
        'orange': '#D08770',
        'yellow': '#EBCB8B',
        'green': '#A3BE8C',
        'cyan': '#88C0D0',
        'blue': '#81A1C1',
        'purple': '#B48EAD',
        'teal': '#8FBCBB',
      },
    },
    'accents': [
      {
        'id': 'frost',
        'name': {
          'zh': '霜蓝',
          'en': 'Frost',
        },
        'light': '#5E81AC',
        'dark': '#88C0D0',
      },
      {
        'id': 'glacier',
        'name': {
          'zh': '冰川',
          'en': 'Glacier',
        },
        'light': '#5E9BB0',
        'dark': '#81A1C1',
      },
      {
        'id': 'aurora-green',
        'name': {
          'zh': '极光绿',
          'en': 'Aurora Green',
        },
        'light': '#7E9B5E',
        'dark': '#A3BE8C',
      },
      {
        'id': 'aurora-purple',
        'name': {
          'zh': '极光紫',
          'en': 'Aurora Purple',
        },
        'light': '#9A6E94',
        'dark': '#B48EAD',
      },
      {
        'id': 'aurora-orange',
        'name': {
          'zh': '极光橙',
          'en': 'Aurora Orange',
        },
        'light': '#C0704F',
        'dark': '#D08770',
      },
      {
        'id': 'aurora-red',
        'name': {
          'zh': '极光红',
          'en': 'Aurora Red',
        },
        'light': '#BF616A',
        'dark': '#BF616A',
      },
    ],
  },
  {
    'id': 'oat',
    'name': {
      'zh': '燕麦',
      'en': 'Oat',
    },
    'kind': 'fixed',
    'group': 'clean',
    'order': 60,
    'style': {
      'surfaces': 'raised',
      'controls': 'ink',
      'navIndicator': 'tint',
      'inputs': 'outlined',
      'quote': 'bar',
      'dataColors': 'muted',
    },
    'supportsPureBlack': false,
    'allowCustomAccent': true,
    'light': {
      'bg': '#F4F1EB',
      'fg': '#211D18',
      'fgMuted': '#6E665B',
      'border': '#E6E0D5',
      'roles': {
        'surfaceContainerLowest': '#FFFDFA',
      },
      'hues': {
        'red': '#C8483A',
        'orange': '#C9722E',
        'yellow': '#A98514',
        'green': '#5E8C4A',
        'cyan': '#3C8C8C',
        'blue': '#4474A6',
        'purple': '#8765A8',
        'teal': '#3F8F7A',
      },
    },
    'dark': {
      'bg': '#181614',
      'fg': '#EEE9E1',
      'fgMuted': '#ADA498',
      'border': '#322E29',
      'hues': {
        'red': '#E88475',
        'orange': '#E6A06A',
        'yellow': '#DDBE6A',
        'green': '#9CC084',
        'cyan': '#7FC2C0',
        'blue': '#8FB3DC',
        'purple': '#BCA0D8',
        'teal': '#7EC4B0',
      },
    },
    'accents': [
      {
        'id': 'terracotta',
        'name': {
          'zh': '陶土',
          'en': 'Terracotta',
        },
        'light': '#B9532F',
        'dark': '#E9916F',
      },
      {
        'id': 'olive',
        'name': {
          'zh': '橄榄',
          'en': 'Olive',
        },
        'light': '#66793A',
        'dark': '#A9BD78',
      },
      {
        'id': 'ochre',
        'name': {
          'zh': '赭黄',
          'en': 'Ochre',
        },
        'light': '#A9781A',
        'dark': '#E0B860',
      },
      {
        'id': 'slate',
        'name': {
          'zh': '岩蓝',
          'en': 'Slate',
        },
        'light': '#4A6A8A',
        'dark': '#93B4D6',
      },
      {
        'id': 'plum',
        'name': {
          'zh': '梅紫',
          'en': 'Plum',
        },
        'light': '#8A4F6E',
        'dark': '#D29BBA',
      },
    ],
  },
  {
    'id': 'paper',
    'name': {
      'zh': '纸质',
      'zh_HK': '紙質',
      'zh_TW': '紙質',
      'en': 'Paper',
    },
    'kind': 'fixed',
    'group': 'reading',
    'order': 200,
    'style': {
      'surfaces': 'flat',
      'controls': 'ink',
      'navIndicator': 'bar',
      'inputs': 'underline',
      'shadows': false,
      'titleFont': 'serif',
      'bodyLineHeight': 1.72,
      'quote': 'bar',
      'texture': 'paper',
      'dataColors': 'muted',
      'glass': 'frosted',
    },
    'shape': 'compact',
    'font': {
      'body': 'lxgw-wenkai',
    },
    'supportsPureBlack': false,
    'allowCustomAccent': true,
    'light': {
      'bg': '#F4EEDF',
      'fg': '#2F2A24',
      'fgMuted': '#6B6257',
      'border': '#E0D6C2',
      'hues': {
        'red': '#B23A2E',
        'orange': '#B5652A',
        'yellow': '#A88420',
        'green': '#3C6E47',
        'cyan': '#2E7A7A',
        'blue': '#2F5D8A',
        'purple': '#6E4A8A',
      },
    },
    'dark': {
      'bg': '#1F1C18',
      'fg': '#E8DFCF',
      'fgMuted': '#A99F90',
      'border': '#3A342C',
      'hues': {
        'red': '#E08A7E',
        'orange': '#E3A06F',
        'yellow': '#D9BF73',
        'green': '#8FC19A',
        'cyan': '#86C2BF',
        'blue': '#8DB3DA',
        'purple': '#B9A0D2',
      },
    },
    'accents': [
      {
        'id': 'ink-blue',
        'name': {
          'zh': '墨蓝',
          'en': 'Ink Blue',
        },
        'light': '#2F5D8A',
        'dark': '#8DB3DA',
      },
      {
        'id': 'vermilion',
        'name': {
          'zh': '朱红',
          'en': 'Vermilion',
        },
        'light': '#B23A2E',
        'dark': '#E08A7E',
      },
      {
        'id': 'ink-green',
        'name': {
          'zh': '墨绿',
          'en': 'Ink Green',
        },
        'light': '#3C6E47',
        'dark': '#8FC19A',
      },
      {
        'id': 'ochre',
        'name': {
          'zh': '赭石',
          'en': 'Ochre',
        },
        'light': '#9A5B2E',
        'dark': '#D9A271',
      },
      {
        'id': 'ink',
        'name': {
          'zh': '墨色',
          'en': 'Ink',
        },
        'light': '#3A342C',
        'dark': '#D8CFC0',
      },
    ],
  },
  {
    'id': 'solarized',
    'name': {
      'zh': 'Solarized',
      'en': 'Solarized',
    },
    'kind': 'fixed',
    'group': 'code',
    'order': 130,
    'style': {
      'dataColors': 'harmonized',
    },
    'supportsPureBlack': false,
    'allowCustomAccent': true,
    'light': {
      'bg': '#FDF6E3',
      'fg': '#586E75',
      'fgMuted': '#657B83',
      'border': '#EEE8D5',
      'error': '#DC322F',
      'hues': {
        'red': '#DC322F',
        'orange': '#CB4B16',
        'yellow': '#B58900',
        'green': '#859900',
        'cyan': '#2AA198',
        'blue': '#268BD2',
        'purple': '#6C71C4',
        'pink': '#D33682',
      },
    },
    'dark': {
      'bg': '#002B36',
      'fg': '#93A1A1',
      'fgMuted': '#839496',
      'border': '#073642',
      'error': '#DC322F',
      'hues': {
        'red': '#DC322F',
        'orange': '#CB4B16',
        'yellow': '#B58900',
        'green': '#859900',
        'cyan': '#2AA198',
        'blue': '#268BD2',
        'purple': '#6C71C4',
        'pink': '#D33682',
      },
    },
    'accents': [
      {
        'id': 'blue',
        'name': {
          'zh': '蓝',
          'en': 'Blue',
        },
        'light': '#268BD2',
        'dark': '#268BD2',
      },
      {
        'id': 'cyan',
        'name': {
          'zh': '青',
          'en': 'Cyan',
        },
        'light': '#2AA198',
        'dark': '#2AA198',
      },
      {
        'id': 'green',
        'name': {
          'zh': '绿',
          'en': 'Green',
        },
        'light': '#859900',
        'dark': '#859900',
      },
      {
        'id': 'yellow',
        'name': {
          'zh': '黄',
          'en': 'Yellow',
        },
        'light': '#B58900',
        'dark': '#B58900',
      },
      {
        'id': 'orange',
        'name': {
          'zh': '橙',
          'en': 'Orange',
        },
        'light': '#CB4B16',
        'dark': '#CB4B16',
      },
      {
        'id': 'red',
        'name': {
          'zh': '红',
          'en': 'Red',
        },
        'light': '#DC322F',
        'dark': '#DC322F',
      },
      {
        'id': 'magenta',
        'name': {
          'zh': '品红',
          'en': 'Magenta',
        },
        'light': '#D33682',
        'dark': '#D33682',
      },
      {
        'id': 'violet',
        'name': {
          'zh': '紫',
          'en': 'Violet',
        },
        'light': '#6C71C4',
        'dark': '#6C71C4',
      },
    ],
  },
  {
    'id': 'terminal',
    'name': {
      'zh': '磷光',
      'zh_HK': '磷光',
      'zh_TW': '磷光',
      'en': 'Phosphor',
    },
    'kind': 'fixed',
    'group': 'code',
    'order': 160,
    'style': {
      'surfaces': 'outlined',
      'navIndicator': 'bar',
      'inputs': 'outlined',
      'shadows': false,
      'titleFont': 'mono',
      'quote': 'bar',
      'dataColors': 'mono',
      'glass': 'frosted',
    },
    'shape': 'sharp',
    'font': {
      'mono': 'firacode',
    },
    'supportsPureBlack': true,
    'allowCustomAccent': true,
    'light': {
      'bg': '#F5F5F0',
      'fg': '#1A1A1A',
      'fgMuted': '#5A5A5A',
      'border': '#DADAD2',
      'hues': {
        'red': '#C4001E',
        'orange': '#B35900',
        'yellow': '#8F7A00',
        'green': '#0A7A2F',
        'cyan': '#00708A',
        'blue': '#1F4FCC',
        'purple': '#8A1FA8',
      },
    },
    'dark': {
      'bg': '#0A0E0A',
      'fg': '#D6E2D6',
      'fgMuted': '#8FA88F',
      'border': '#1F2A1F',
      'hues': {
        'red': '#FF5555',
        'orange': '#FFAA33',
        'yellow': '#FFFF55',
        'green': '#55FF55',
        'cyan': '#55FFFF',
        'blue': '#5599FF',
        'purple': '#FF55FF',
      },
    },
    'accents': [
      {
        'id': 'phosphor',
        'name': {
          'zh': '荧光绿',
          'en': 'Phosphor',
        },
        'light': '#0A7A2F',
        'dark': '#33FF66',
      },
      {
        'id': 'amber',
        'name': {
          'zh': '琥珀',
          'en': 'Amber',
        },
        'light': '#9A6200',
        'dark': '#FFB000',
      },
      {
        'id': 'cyan',
        'name': {
          'zh': '青',
          'en': 'Cyan',
        },
        'light': '#00708A',
        'dark': '#00E5FF',
      },
      {
        'id': 'mono',
        'name': {
          'zh': '单色',
          'en': 'Mono',
        },
        'light': '#333333',
        'dark': '#E0E0E0',
      },
    ],
  },
  {
    'id': 'tokyo-night',
    'name': {
      'zh': 'Tokyo Night',
      'en': 'Tokyo Night',
    },
    'kind': 'fixed',
    'group': 'code',
    'order': 140,
    'style': {
      'dataColors': 'harmonized',
    },
    'supportsPureBlack': false,
    'allowCustomAccent': true,
    'light': {
      'bg': '#E1E2E7',
      'fg': '#3760BF',
      'fgMuted': '#6172B0',
      'border': '#C4C8DA',
      'hues': {
        'red': '#F52A65',
        'orange': '#B15C00',
        'yellow': '#8C6C3E',
        'green': '#587539',
        'cyan': '#007197',
        'blue': '#2E7DE9',
        'purple': '#9854F1',
        'teal': '#118C74',
      },
    },
    'dark': {
      'bg': '#1A1B26',
      'fg': '#C0CAF5',
      'fgMuted': '#A9B1D6',
      'border': '#292E42',
      'hues': {
        'red': '#F7768E',
        'orange': '#FF9E64',
        'yellow': '#E0AF68',
        'green': '#9ECE6A',
        'cyan': '#7DCFFF',
        'blue': '#7AA2F7',
        'purple': '#BB9AF7',
        'teal': '#73DACA',
      },
    },
    'accents': [
      {
        'id': 'blue',
        'name': {
          'zh': '蓝',
          'en': 'Blue',
        },
        'light': '#2E7DE9',
        'dark': '#7AA2F7',
      },
      {
        'id': 'purple',
        'name': {
          'zh': '紫',
          'en': 'Purple',
        },
        'light': '#9854F1',
        'dark': '#BB9AF7',
      },
      {
        'id': 'cyan',
        'name': {
          'zh': '青',
          'en': 'Cyan',
        },
        'light': '#007197',
        'dark': '#7DCFFF',
      },
      {
        'id': 'green',
        'name': {
          'zh': '绿',
          'en': 'Green',
        },
        'light': '#587539',
        'dark': '#9ECE6A',
      },
      {
        'id': 'orange',
        'name': {
          'zh': '橙',
          'en': 'Orange',
        },
        'light': '#B15C00',
        'dark': '#FF9E64',
      },
      {
        'id': 'red',
        'name': {
          'zh': '红',
          'en': 'Red',
        },
        'light': '#F52A65',
        'dark': '#F7768E',
      },
    ],
  },
];
