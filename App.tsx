/**
 * Sample React Native App — WITH react-native-fs (native module).
 * On the `with-rnfs` branch. Imports RNFS at module scope so that if the
 * native module is missing from the build (stale autolinking.json), the app
 * crashes at import with "Cannot read property 'RNFSFileTypeRegular' of null".
 *
 * @format
 */

import { useEffect, useState } from 'react';
import {
  SafeAreaView,
  ScrollView,
  StatusBar,
  StyleSheet,
  Text,
  useColorScheme,
  View,
} from 'react-native';
import RNFS from 'react-native-fs';

function App() {
  const isDarkMode = useColorScheme() === 'dark';
  const [state, setState] = useState<string>('checking…');

  useEffect(() => {
    // Touch the native module. If RNFSManager is null (stale autolinking),
    // this throws before we get here — the whole bundle fails to evaluate.
    try {
      const files = RNFS.DocumentDirectoryPath;
      setState(`react-native-fs OK\nDocumentDirectoryPath:\n${files}`);
    } catch (e) {
      setState(`react-native-fs FAILED:\n${String(e)}`);
    }
  }, []);

  return (
    <SafeAreaView style={styles.container}>
      <StatusBar barStyle={isDarkMode ? 'light-content' : 'dark-content'} />
      <ScrollView contentContainerStyle={styles.content}>
        <Text style={styles.title}>pnpm autolinking repro — with-rnfs</Text>
        <View style={styles.box}>
          <Text style={styles.mono}>{state}</Text>
        </View>
      </ScrollView>
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1 },
  content: { padding: 24, gap: 16 },
  title: { fontSize: 18, fontWeight: '600' },
  box: { padding: 16, borderRadius: 8, backgroundColor: '#8883' },
  mono: { fontFamily: 'Courier', fontSize: 13 },
});

export default App;
