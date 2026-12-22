package main

import (
	"fmt"

	"acme.org/contracts"
)

func main() {
	item := &contracts.Item{Id: "1", Name: "Quarkus"}
	fmt.Println(item.GetName())
}
