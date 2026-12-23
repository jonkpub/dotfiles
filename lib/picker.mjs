// SSH and machines without a compositor use the same choices and validation.
import {createInterface} from 'node:readline/promises'
import {integrations,applyIntegrations} from './integrations.mjs'

const items=integrations().filter(item=>item.enabled)
console.log('Workspace integrations')
items.forEach((item,i)=>console.log('  '+(i+1)+'. '+item.name+'  ['+item.status+']  '+item.note))
if (!process.stdin.isTTY) {
  console.log('Run ~/.local/bin/workspace integrations in an interactive terminal to choose tools.')
} else {
  const prompt=createInterface({input:process.stdin,output:process.stdout})
  try {
    const line=await prompt.question('Select numbers separated by spaces or press Enter to skip > ')
    const picks=[]
    for (const value of new Set(line.trim().split(/\s+/).filter(Boolean))) {
      const item=items[Number(value)-1]
      if (!item) throw Error('Invalid integration number')
      let mode=item.mode
      if (item.modes.length) {
        const choice=await prompt.question(item.name+' · '+item.modes.map((m,i)=>'['+(i+1)+'] '+m).join(' ')+' > ')
        if (choice) mode=Number(choice)-1
      }
      picks.push({id:item.id,mode})
    }
    if (picks.length && (await prompt.question('Apply selected integrations? [y/N] ')).toLowerCase()==='y') {
      for (const [name,row] of applyIntegrations(picks)) {
        console.log(name,row.result)
        if (row.failed) process.exitCode=1
      }
    }
  } catch (error) {
    console.error(error.message)
    process.exitCode=1
  } finally { prompt.close() }
}
