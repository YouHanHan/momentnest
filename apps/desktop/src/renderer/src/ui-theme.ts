import type { GlobalThemeOverrides } from 'naive-ui'
import { themePalette as palette } from '../../shared/theme-palette'

/** 桌面组件库共用「暖霞奶油」主题，保持紧凑尺寸与克制暖影。 */
export const uiTheme: GlobalThemeOverrides = {
  common: {
    primaryColor: palette.primary,
    primaryColorHover: palette['primary-hover'],
    primaryColorPressed: palette['primary-pressed'],
    primaryColorSuppl: palette['primary-text'],
    textColorBase: palette.ink,
    textColor1: palette.ink,
    textColor2: palette.secondary,
    textColor3: palette.muted,
    bodyColor: palette.background,
    cardColor: palette.surface,
    modalColor: palette.surface,
    popoverColor: palette.surface,
    inputColor: palette.surface,
    tableColor: palette.surface,
    actionColor: palette.raised,
    hoverColor: palette.selected,
    errorColor: palette.error,
    warningColor: palette.warning,
    borderColor: palette.line,
    dividerColor: palette.line,
    borderRadius: '12px',
    borderRadiusSmall: '10px',
    fontSize: '13px',
    fontSizeSmall: '12px',
    heightSmall: '32px',
    heightMedium: '36px',
    fontFamily: '"Microsoft YaHei UI", "Microsoft YaHei", sans-serif',
    boxShadow2: '0 8px 24px rgba(80, 48, 30, .08)',
    boxShadow3: '0 18px 48px rgba(80, 48, 30, .14)',
  },
  Checkbox: {
    colorChecked: palette.primary,
    checkMarkColor: palette['on-primary'],
    borderChecked: `1px solid ${palette.primary}`,
  },
  Switch: {
    railColorActive: palette.primary,
    buttonBoxShadow: '0 1px 4px rgba(80, 48, 30, .2)',
  },
  DatePicker: { panelBorderRadius: '14px', itemBorderRadius: '8px', itemCellHeight: '30px' },
  Select: {
    peers: {
      InternalSelection: { borderRadius: '10px' },
      InternalSelectMenu: { borderRadius: '12px', optionHeightSmall: '32px' },
    },
  },
  Popover: { borderRadius: '12px', padding: '8px' },
  Modal: { peers: { Dialog: { borderRadius: '18px' }, Card: { borderRadius: '18px' } } },
}
