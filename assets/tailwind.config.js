/** @type {import('tailwindcss').Config} */
module.exports = {
  content: [
    "../lib/quiz_show_web.ex",
    "../lib/quiz_show_web/**/*.*ex",
    "./js/**/*.js",
  ],
  theme: {
    extend: {
      colors: {
        brand: {
          yellow: '#fccd6c',
          black: '#000000',
          white: '#ffffff',
        },
        secondary: {
          mint: '#acd9b7',
          pink: '#fcc5f3',
          deepgreen: '#5d7763',
          olive: '#3d4d41',
          blackgreen: '#28332a',
          darkgray: '#333333',
        },
      },
      backgroundColor: {
        'brand-yellow': '#fccd6c',
        'brand-black': '#000000',
        'brand-white': '#ffffff',
      },
      textColor: {
        'brand-yellow': '#fccd6c',
        'brand-black': '#000000',
        'brand-white': '#ffffff',
      },
      borderColor: {
        'brand-yellow': '#fccd6c',
        'brand-black': '#000000',
        'brand-white': '#ffffff',
      },
    },
  },
  plugins: [],
} 