// Keep the ForcAD palette. Apply the same 60% fill to rows, services and the legend.
import { t as podium, d as team, b as colors, c as pending } from './index.2e04400c.js'

export const a = index => (podium[index] || team) + '99'
export const g = status => (colors[status] || pending) + '99'
