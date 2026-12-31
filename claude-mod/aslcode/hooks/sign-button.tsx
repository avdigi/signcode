import type { ClientModule } from 'claude-code'

/** `beside` the message box, `above` it when the window is too narrow, or plain `text` in a terminal. */
type Props = { state: 'idle' | 'on' | 'busy'; place: 'beside' | 'above' | 'text' }

// The spot beside the message box takes only boxes and text, no pictures, so
// the icon is drawn from small boxes on a half-pixel grid. It's Google's
// "sign_language" (Material Symbols, Apache 2.0) at 20 px: x_y_w_h_ink in base
// 36, ink 2 for a full pixel and 1 for a soft edge.
const HANDS = 'i_1_2_1_1 h_2_1_2_1 i_2_3_2_2 l_2_1_1_1 u_2_1_1_1 v_2_1_8_2 w_2_1_1_1 c_3_3_1_1 l_3_1_3_2 m_3_1_1_1 t_3_1_1_1 u_3_1_9_2 w_3_1_9_2 x_3_1_1_1 c_4_3_2_2 f_4_1_1_1 i_4_1_1_1 j_4_2_1_2 m_4_2_3_2 o_4_1_1_1 t_4_1_8_2 x_4_1_c_2 f_5_2_3_2 h_5_1_1_1 j_5_1_1_1 k_5_1_1_2 o_5_1_4_2 p_5_1_1_1 s_5_1_2_1 c_6_1_1_1 d_6_2_1_2 h_6_1_4_2 i_6_1_1_1 l_6_1_1_1 p_6_1_3_2 q_6_1_1_1 y_6_1_2_1 e_7_1_1_1 i_7_1_3_2 j_7_1_1_1 m_7_1_1_1 n_7_1_1_2 q_7_3_3_2 b_8_2_1_1 f_8_1_1_1 g_8_1_1_2 j_8_2_3_2 l_8_1_1_1 n_8_1_1_1 y_8_1_d_2 a_9_1_2_1 b_9_3_2_2 e_9_1_1_1 g_9_1_1_1 l_9_1_3_2 m_9_1_1_1 p_9_1_1_1 z_9_1_2_1 e_a_1_1_2 i_a_1_1_1 m_a_1_2_2 n_a_1_1_1 q_a_1_1_1 r_a_2_1_2 v_a_1_1_1 b_b_1_1_1 c_b_2_1_2 e_b_1_2_1 j_b_1_1_1 k_b_1_1_2 r_b_1_1_1 s_b_1_1_2 z_b_1_9_2 c_c_2_1_1 k_c_3_1_1 t_c_2_1_1 w_c_1_2_1 g_d_2_1_1 10_d_1_1_1 a_e_3_1_1 f_e_1_1_1 g_e_3_5_2 j_e_1_1_1 10_e_1_4_2 a_f_3_2_2 d_f_1_1_1 f_f_1_2_2 j_f_1_8_2 k_f_1_1_1 k_g_2_4_2 m_g_1_1_1 x_g_1_2_1 a_h_3_1_1 f_h_1_1_1 m_h_1_4_2 n_h_1_1_1 n_i_1_4_2 o_i_1_1_1 w_i_1_1_1 x_i_1_4_2 10_i_1_1_1 g_j_1_1_1 h_j_2_4_2 o_j_2_3_2 q_j_1_1_1 w_j_1_3_2 5_k_1_1_1 6_k_b_3_2 k_k_1_3_2 l_k_1_1_1 q_k_1_4_2 r_k_1_1_1 v_k_1_2_1 z_k_1_1_1 5_l_1_2_2 r_l_1_g_2 s_l_1_1_1 y_l_1_1_1 o_m_1_1_1 p_m_1_1_2 s_m_1_f_2 t_m_1_1_1 w_m_2_1_1 6_n_e_1_1 p_n_1_1_1 t_n_1_c_2 q_o_1_a_1 2_p_c_3_2 e_p_1_1_1 1_q_1_1_1 e_q_1_1_2 e_r_1_1_1 3_s_b_1_1 4_u_a_3_2 e_u_1_1_1 3_v_1_2_1 e_v_1_1_2 e_w_1_1_1 5_x_9_1_1 p_y_1_1_1 q_y_1_4_2 7_z_j_3_2 t_z_1_1_1 6_10_1_1_1 r_11_1_1_1 8_12_i_1_1'
  .split(' ').map(r => r.split('_').map(n => parseInt(n, 36)) as [number, number, number, number, number])

// Claude's desktop app draws this spot in a 13 px code font: a column is 7.8 px
// and a row 16 px. Sizes below are in pixels, turned into those.
const px = (x: number, y: number, w: number, h: number) =>
  ({ position: 'absolute' as const, left: x / 7.8, top: y / 16, width: w / 7.8, height: h / 16 })

const SIZE = 28          // the send button's size
// Only painted parts hear the pointer. This paints without showing, in any theme.
const UNSEEN = '#00000001'

const SignButton: ClientModule<Props, { over: boolean }> = ({ state, place }, surface) => {
  const { Box, Text } = surface.elements
  const over = surface.state?.over === true && state !== 'busy'
  const label = state === 'on' ? 'Done' : 'Sign'
  surface.onPointer(e => {
    if (e.type === 'enter') surface.setState({ over: true })
    if (e.type === 'leave') surface.setState({ over: false })
    // The size reads 0 until the first layout.
    const inside = e.x >= 0 && e.y >= 0 && e.x < (surface.columns || Infinity) && e.y < (surface.rows || Infinity)
    if (e.type === 'up' && inside && state !== 'busy' && (e.button ?? 'left') === 'left')
      surface.post({ action: state === 'on' ? 'stop' : 'start' })
  })

  if (place === 'text') {
    const color = state === 'on' ? 'error' : over ? 'claude' : undefined
    return <Box borderStyle="round" borderColor={color ?? 'promptBorder'} paddingX={1}><Text bold color={color ?? 'text'}>{label}</Text></Box>
  }

  // Beside: level with the send button, the label under it. Above: a chip at the
  // right end, solid because messages scroll behind it, the label before it.
  const above = place === 'above'
  const left = above ? 50 : 0, top = above ? 0 : 12
  const fill = state === 'on' ? (over ? 'claudeShimmer' : 'claude') : above ? 'composerSidebarBackground' : over ? 'promptBorderShimmer' : UNSEEN
  const edge = above && state !== 'on' ? (over ? 'promptBorder' : 'promptBorderShimmer') : UNSEEN
  return (
    <Box width="100%" height="100%">
      <Box {...px(left, top, SIZE, SIZE)} borderStyle="single" borderColor={edge} backgroundColor={fill} paddingX={0} paddingY={0} />
      {state === 'on'
        ? [<Box {...px(left + 9, top + 10, 10, 8)} backgroundColor="inverseText" />, <Box {...px(left + 10, top + 9, 8, 10)} backgroundColor="inverseText" />]
        : HANDS.map(([x, y, w, tall, ink]) => <Box {...px(left + 4 + x / 2, top + 4 + y / 2, w / 2, tall / 2)} backgroundColor={ink === 2 && state !== 'busy' ? 'text' : 'inactive'} />)}
      {over && <Box {...(above ? px(11, 6, 39, 16) : px(0, 60, 39, 16))} backgroundColor={above ? 'composerSidebarBackground' : UNSEEN}><Text color="inactive">{label}</Text></Box>}
    </Box>
  )
}

export default SignButton
