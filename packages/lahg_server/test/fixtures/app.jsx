import './styles.css';
import { Card } from './card.jsx';

const items = ['Satu', 'Dua', 'Tiga'];
const tone = 'blue';

function Item({ index, children }) {
  return (
    <li className="item">
      {index}. {children}
    </li>
  );
}

function App() {
  const showList = true;
  return (
    <div className="page" style={{ padding: 16 }}>
      <h1 className="title">Halo World</h1>
      {showList && (
        <ul>
          {items.map((item, i) => (
            <Item key={item} index={i + 1}>
              {item}
            </Item>
          ))}
        </ul>
      )}
      <Card title="Kartu">
        <p>Isi kartu</p>
      </Card>
      <p className={css`color: ${tone}; font-weight: bold;`}>CSS-in-JS</p>
      <span>{items.length} item</span>
    </div>
  );
}

export default App;
