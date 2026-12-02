module.exports = {
  future: {
    hoverOnlyWhenSupported: true
  },
  plugins: [
    require('daisyui')
  ],
  daisyui: {
    themes: [
      {
        docuseal: {
          'color-scheme': 'light',
          primary: '#e3e8ee',
          secondary: '#c8102e',
          accent: '#c8102e',
          neutral: '#0a2540',
          'base-100': '#ffffff',
          'base-200': '#f4f6f8',
          'base-300': '#e3e8ee',
          'base-content': '#0a2540',
          '--rounded-btn': '1.9rem',
          '--tab-border': '2px',
          '--tab-radius': '.5rem'
        }
      }
    ]
  }
}
